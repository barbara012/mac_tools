import AppKit
import Darwin
import Foundation

enum SafeCleanerError: LocalizedError {
    case protectedPath(String)
    case symlinkDirectoryRefused(String)
    case permissionDenied(String)
    case appManagementRequired(String)
    case invalidCommand(String)
    case commandFailed(String)

    var errorDescription: String? {
        switch self {
        case .protectedPath(let path):
            return "安全护栏已拦截受保护目录或数据库：\(path)"
        case .symlinkDirectoryRefused(let path):
            return "安全护栏已拦截软链接目录（防止跨目录误删）：\(path)"
        case .permissionDenied(let path):
            return "权限不足（可能受系统保护或需管理员授权）：\(path)"
        case .appManagementRequired(let name):
            return "需授予 macOS「App 管理」权限才能卸载「\(name)」（或在访达中手动移入废纸篓）"
        case .invalidCommand(let detail):
            return "安全护栏已拦截非法命令参数：\(detail)"
        case .commandFailed(let detail):
            return "安全命令执行失败：\(detail)"
        }
    }
}

actor SafeCleaner {
    private let fm = FileManager.default
    private let homePath = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
    private let canonicalHomePath = FileManager.default.homeDirectoryForCurrentUser
        .resolvingSymlinksInPath().standardizedFileURL.path

    private var forbiddenExactPaths: Set<String> {
        var set: Set<String> = [
            "/",
            "/System",
            "/System/Volumes",
            "/System/Volumes/Data",
            "/Volumes",
            "/Applications",
            "/Applications/Safari.app",
            "/Applications/CleanLens.app",
            "/Library",
            "/Library/Application Support",
            "/Library/Caches",
            "/Library/Input Methods",
            "/Library/Preferences",
            "/Library/LaunchAgents",
            "/Library/LaunchDaemons",
            "/Users",
            "/bin",
            "/sbin",
            "/usr",
            "/var",
            "/etc",
            "/private",
            "/private/var",
            "/private/etc"
        ]
        for h in [homePath, canonicalHomePath] {
            set.formUnion([
                h,
                "\(h)/Desktop",
                "\(h)/Documents",
                "\(h)/Downloads",
                "\(h)/Pictures",
                "\(h)/Movies",
                "\(h)/Music",
                "\(h)/Library",
                "\(h)/Library/Application Support",
                "\(h)/Library/Application Support/CleanLens",
                "\(h)/Library/Application Support/MobileSync",
                "\(h)/Library/Caches",
                "\(h)/Library/Input Methods",
                "\(h)/Library/Preferences",
                "\(h)/Library/Containers",
                "\(h)/Library/Group Containers",
                "\(h)/Library/CloudStorage",
                "\(h)/Library/Mobile Documents",
                "\(h)/Library/Keychains",
                "\(h)/Library/Mail",
                "\(h)/Library/Messages",
                "\(h)/Library/Safari",
                "\(h)/Library/Photos",
                "\(h)/.ssh",
                "\(h)/.gnupg"
            ])
        }
        return set
    }

    private func isProtectedPrefix(_ path: String) -> Bool {
        if path == "/" || path.hasPrefix("/System") || path.hasPrefix("/usr")
            || path.hasPrefix("/bin") || path.hasPrefix("/sbin") || path.hasPrefix("/private/etc") {
            return true
        }
        for h in [homePath, canonicalHomePath] {
            let criticalSubtrees = [
                "\(h)/Library/Keychains",
                "\(h)/.ssh",
                "\(h)/.gnupg",
                "\(h)/Library/Application Support/CleanLens",
                "\(h)/Library/Application Support/MobileSync",
                "\(h)/Library/CloudStorage",
                "\(h)/Library/Mobile Documents"
            ]
            for prefix in criticalSubtrees {
                if path == prefix || path.hasPrefix(prefix + "/") {
                    return true
                }
            }
        }
        return false
    }

    private func isProtectedWeChatDatabase(_ path: String) -> Bool {
        let lower = path.lowercased()
        let inWeChat = lower.contains("/com.tencent.xinwechat") || lower.contains("/xwechat_files")
        guard inWeChat else { return false }
        if lower.contains("/db_storage") || lower.contains("/database/")
            || lower.hasSuffix("/db_storage") || lower.hasSuffix("/database")
            || lower.hasSuffix(".db") || lower.hasSuffix(".db-wal") || lower.hasSuffix(".db-shm")
            || lower.hasSuffix(".db-journal") || lower.hasSuffix(".sqlite") || lower.hasSuffix(".sqlite3")
            || lower.hasSuffix("/com.tencent.xinwechat") || lower.hasSuffix("/xwechat_files") {
            return true
        }
        return false
    }

    /// Validates BOTH lexical path and symlink-resolved canonical path against all safety guardrails.
    func validateSafeToRemove(
        _ url: URL,
        allowTrash: Bool = false,
        allowThirdPartyAppUninstall: Bool = false,
        allowExternalVolumeMedia: Bool = false,
        allowTemporaryTestRoot: String? = nil
    ) throws {
        let std = url.standardizedFileURL.path
        let isLeafSymlink = FastDiskSizer.isSymbolicLink(path: std)
        // If leaf is a symlink, deleting it unlinks the symlink itself; validate its parent canonical path
        // so we never operate inside a forbidden directory via an ancestor symlink!
        let canonicalCheckPath: String = isLeafSymlink
            ? url.deletingLastPathComponent().resolvingSymlinksInPath()
                .appendingPathComponent(url.lastPathComponent).standardizedFileURL.path
            : url.resolvingSymlinksInPath().standardizedFileURL.path

        if allowTrash && (std == "\(homePath)/.Trash" || canonicalCheckPath == "\(canonicalHomePath)/.Trash") {
            return
        }

        // Check BOTH lexical and canonical paths against exact forbidden set & critical subtrees
        for candidate in [std, canonicalCheckPath] {
            if forbiddenExactPaths.contains(candidate) {
                throw SafeCleanerError.protectedPath(candidate)
            }
            if isProtectedPrefix(candidate) {
                throw SafeCleanerError.protectedPath(candidate)
            }
            if !allowThirdPartyAppUninstall && isProtectedWeChatDatabase(candidate) {
                throw SafeCleanerError.protectedPath(candidate)
            }
        }

        // Optional isolated temp root (used strictly by automated test suite)
        if let testRoot = allowTemporaryTestRoot {
            let stdTest = URL(fileURLWithPath: testRoot).resolvingSymlinksInPath().standardizedFileURL.path
            if canonicalCheckPath.hasPrefix(stdTest + "/") {
                return
            }
        }

        // Standard user home subtree
        if canonicalCheckPath.hasPrefix(canonicalHomePath + "/") && std.hasPrefix(homePath + "/") {
            return
        }

        // Optional external volume media (e.g. user migrated xwechat_files to /Volumes/SSD/...)
        if allowExternalVolumeMedia && canonicalCheckPath.hasPrefix("/Volumes/") {
            let comps = canonicalCheckPath.split(separator: "/")
            // Must be at least /Volumes/<VolumeName>/<Subdir>/<Item> (never a volume root!)
            if comps.count >= 4 {
                return
            }
        }

        if allowThirdPartyAppUninstall {
            // Allow uninstalling specific third-party .app bundles in /Applications, /Library/Input Methods,
            // and associated /Library items.
            let allowedSystemPrefixes = [
                "/Applications/",
                "/Library/Input Methods/",
                "/Library/Application Support/",
                "/Library/Caches/",
                "/Library/Preferences/",
                "/Library/LaunchAgents/",
                "/Library/LaunchDaemons/"
            ]
            if allowedSystemPrefixes.contains(where: { canonicalCheckPath.hasPrefix($0) && std.hasPrefix($0) }) {
                let lowerName = url.lastPathComponent.lowercased()
                if lowerName.hasPrefix("com.apple.") || lowerName == "cleanlens.app" {
                    throw SafeCleanerError.protectedPath(std)
                }
                return
            }
        }

        throw SafeCleanerError.protectedPath(std)
    }

    struct CleanOutcome: Sendable {
        let reclaimedBytes: Int64
        let succeededCount: Int
        let failedItems: [(name: String, error: String)]
    }

    private struct BatchTrashResult: Sendable {
        let movedBytes: Int64
        let movedCount: Int
        let failures: [(String, String)]
    }

    // MARK: - Clean Junk Items (Measures Real Reclaimed Delta!)

    func cleanJunkItems(
        _ items: [JunkItem],
        mode: DeletionMode,
        onProgress: @Sendable @escaping (CleanProgress) -> Void
    ) async -> CleanOutcome {
        var totalReclaimed: Int64 = 0
        var succeeded = 0
        var failures: [(String, String)] = []
        let initialFree = DiskMetrics.currentDiskStatus().rawFreeBytes

        for (index, item) in items.enumerated() {
            if Task.isCancelled { break }

            onProgress(CleanProgress(
                currentItemName: item.name,
                subDetail: "正在准备清理（第 \(index + 1)/\(items.count) 项）...",
                completed: index,
                total: items.count,
                reclaimedSoFar: totalReclaimed
            ))

            do {
                switch item.actionKind {
                case .reportOnly:
                    // Strict safety guardrail: report-only items are read-only transparency entries and NEVER deleted.
                    continue
                case .thinSnapshots:
                    let requestedBytes: Int64
                    if case .thinSnapshots(let bytes) = item.safeCommand {
                        requestedBytes = max(bytes, item.sizeBytes)
                    } else {
                        requestedBytes = item.sizeBytes
                    }
                    onProgress(CleanProgress(
                        currentItemName: item.name,
                        subDetail: "正在执行 tmutil thinlocalsnapshots 释放 APFS 本地快照...",
                        completed: index,
                        total: items.count,
                        reclaimedSoFar: totalReclaimed
                    ))
                    let result = await thinLocalSnapshotsNow(targetBytes: requestedBytes)
                    if result.ok {
                        totalReclaimed += result.freedBytes > 0 ? result.freedBytes : item.sizeBytes
                        succeeded += 1
                    } else {
                        failures.append((item.name, "tmutil 瘦身未返回成功"))
                    }
                case .runSafeCommand:
                    guard let command = item.safeCommand else {
                        throw SafeCleanerError.invalidCommand("缺少白名单命令定义")
                    }
                    onProgress(CleanProgress(
                        currentItemName: item.name,
                        subDetail: "正在执行安全命令：\(command.commandString)",
                        completed: index,
                        total: items.count,
                        reclaimedSoFar: totalReclaimed
                    ))
                    let freed = try await executeSafeCommand(command, fallbackEstimatedBytes: item.sizeBytes)
                    totalReclaimed += freed
                    succeeded += 1
                case .emptyTrash:
                    let freed = try await emptyTrashDirectoryLive(
                        itemIndex: index,
                        totalItems: items.count,
                        baseReclaimed: totalReclaimed,
                        initialFreeBytes: initialFree,
                        onProgress: onProgress
                    )
                    totalReclaimed += freed
                    succeeded += 1
                case .deleteContents:
                    let freed = try await deleteContentsLive(
                        of: item.url,
                        itemName: item.name,
                        itemIndex: index,
                        totalItems: items.count,
                        baseReclaimed: totalReclaimed,
                        initialFreeBytes: initialFree,
                        mode: mode,
                        onProgress: onProgress
                    )
                    totalReclaimed += freed
                    succeeded += 1
                case .deleteItem:
                    let freed = try await deleteSingleWithHeartbeat(
                        item.url,
                        itemName: item.name,
                        itemIndex: index,
                        totalItems: items.count,
                        baseReclaimed: totalReclaimed,
                        initialFreeBytes: initialFree,
                        mode: mode,
                        allowThirdPartyApp: false,
                        onProgress: onProgress
                    )
                    totalReclaimed += freed
                    succeeded += 1
                case .deleteBundleOfPaths:
                    var bundleFreed: Int64 = 0
                    var anyOK = false
                    var lastErr: Error?
                    for (subIdx, u) in item.allURLs.enumerated() {
                        if Task.isCancelled { break }
                        onProgress(CleanProgress(
                            currentItemName: item.name,
                            subDetail: "正在清理关联残留 \(subIdx + 1)/\(item.allURLs.count)：\(u.lastPathComponent)",
                            completed: index,
                            total: items.count,
                            reclaimedSoFar: totalReclaimed + bundleFreed
                        ))
                        do {
                            let f = try deleteSingleMeasured(u, mode: mode, allowThirdPartyApp: false)
                            bundleFreed += f
                            anyOK = true
                        } catch {
                            lastErr = error
                        }
                    }
                    if anyOK {
                        totalReclaimed += bundleFreed
                        succeeded += 1
                    } else if let err = lastErr {
                        throw err
                    }
                }
            } catch {
                failures.append((item.name, error.localizedDescription))
            }
        }

        onProgress(CleanProgress(
            currentItemName: Task.isCancelled ? "已取消剩余清理" : "清理完成",
            subDetail: "",
            completed: succeeded,
            total: items.count,
            reclaimedSoFar: totalReclaimed
        ))

        return CleanOutcome(
            reclaimedBytes: totalReclaimed,
            succeededCount: succeeded,
            failedItems: failures
        )
    }

    // MARK: - Uninstall App & ALL Selected Associated Artifacts

    func cleanAppArtifacts(
        _ artifacts: [AppArtifact],
        mode: DeletionMode,
        onProgress: @Sendable @escaping (CleanProgress) -> Void
    ) async -> CleanOutcome {
        var totalReclaimed: Int64 = 0
        var succeeded = 0
        var failures: [(String, String)] = []
        var needsElevation: [(artifact: AppArtifact, beforeBytes: Int64)] = []

        // Order: LaunchAgents first (unload before deleting!) -> data/caches/prefs -> .app bundle last
        let ordered = artifacts.sorted { a, b in
            let rank: (AppArtifactKind) -> Int = {
                switch $0 {
                case .launchAgents: return 0
                case .appBundle: return 2
                default: return 1
                }
            }
            return rank(a.kind) < rank(b.kind)
        }

        for (index, art) in ordered.enumerated() {
            if Task.isCancelled { break }
            onProgress(CleanProgress(
                currentItemName: art.name,
                completed: index,
                total: ordered.count,
                reclaimedSoFar: totalReclaimed
            ))

            let before = FastDiskSizer.measure(url: art.url).bytes
            do {
                if art.kind == .launchAgents {
                    unloadLaunchAgentIfNeeded(at: art.url)
                }
                let freed = try await deleteArtifactWithSystemFallback(art.url, mode: mode)
                totalReclaimed += freed
                succeeded += 1
            } catch let err as SafeCleanerError {
                if case .appManagementRequired = err, Self.isEligibleForAdminElevation(art.url) {
                    needsElevation.append((art, before))
                } else {
                    failures.append((art.name, err.localizedDescription))
                }
            } catch {
                let nsErr = error as NSError
                let isPerm = (nsErr.domain == NSCocoaErrorDomain && (nsErr.code == NSFileWriteNoPermissionError || nsErr.code == NSFileReadNoPermissionError))
                    || (nsErr.domain == NSPOSIXErrorDomain && (nsErr.code == Int(EACCES) || nsErr.code == Int(EPERM)))
                if isPerm && Self.isEligibleForAdminElevation(art.url) {
                    needsElevation.append((art, before))
                } else {
                    failures.append((art.name, error.localizedDescription))
                }
            }
        }

        // Batch-handle root:wheel / App Store apps & /Library/* items with ONE native macOS Touch ID / Password prompt!
        if !needsElevation.isEmpty && !Task.isCancelled {
            onProgress(CleanProgress(
                currentItemName: needsElevation.first?.artifact.name ?? "管理员授权卸载",
                subDetail: "检测到系统/App Store 权限保护，请在弹出窗口输入密码或验证触控 ID...",
                completed: succeeded,
                total: ordered.count,
                reclaimedSoFar: totalReclaimed
            ))

            let elevatedResult = await removeArtifactsWithAdminAuth(needsElevation, mode: mode)
            totalReclaimed += elevatedResult.reclaimedBytes
            succeeded += elevatedResult.succeededCount
            failures.append(contentsOf: elevatedResult.failedItems)
        }

        onProgress(CleanProgress(
            currentItemName: Task.isCancelled ? "已取消剩余卸载" : "卸载清理完成",
            completed: succeeded,
            total: ordered.count,
            reclaimedSoFar: totalReclaimed
        ))

        return CleanOutcome(
            reclaimedBytes: totalReclaimed,
            succeededCount: succeeded,
            failedItems: failures
        )
    }

    static func isEligibleForAdminElevation(_ url: URL) -> Bool {
        let std = url.standardizedFileURL.path
        let prefixes = [
            "/Applications/",
            "/Library/Input Methods/",
            "/Library/Application Support/",
            "/Library/Caches/",
            "/Library/Preferences/",
            "/Library/LaunchAgents/",
            "/Library/LaunchDaemons/"
        ]
        guard prefixes.contains(where: { std.hasPrefix($0) }) else { return false }
        let lowerName = url.lastPathComponent.lowercased()
        if lowerName.hasPrefix("com.apple.") || lowerName == "cleanlens.app" { return false }
        return true
    }

    /// Strict POSIX single-quote escaper — neutralizes spaces, quotes, `$()`, backticks, semicolons, and newlines.
    static func shellSingleQuote(_ value: String) -> String? {
        guard !value.contains("\0") else { return nil }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Escapes a shell command string safely for AppleScript double-quoted string literal.
    static func appleScriptEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    /// Builds a validated, injection-safe shell script for root-owned app/artifact removal.
    func buildElevatedRemovalScript(
        urls: [URL],
        mode: DeletionMode
    ) throws -> String {
        let uid = getuid()
        let gid = getgid()
        let trashDir = "\(homePath)/.Trash"
        let stamp = Int(Date().timeIntervalSince1970)
        var commands: [String] = []

        for (idx, url) in urls.enumerated() {
            try validateSafeToRemove(url, allowThirdPartyAppUninstall: true)
            guard Self.isEligibleForAdminElevation(url) else {
                throw SafeCleanerError.protectedPath(url.path)
            }
            let srcPath = url.standardizedFileURL.path
            guard let qSrc = Self.shellSingleQuote(srcPath) else {
                throw SafeCleanerError.protectedPath(srcPath)
            }

            switch mode {
            case .moveToTrash:
                let baseName = url.lastPathComponent
                let candidateDst = "\(trashDir)/\(baseName)"
                let finalDst = fm.fileExists(atPath: candidateDst)
                    ? "\(trashDir)/\(stamp)-\(idx)-\(baseName)"
                    : candidateDst
                guard let qDst = Self.shellSingleQuote(finalDst) else {
                    throw SafeCleanerError.protectedPath(finalDst)
                }
                commands.append("/bin/mv -f -- \(qSrc) \(qDst) && (/usr/sbin/chown -Rh \(uid):\(gid) -- \(qDst) || true)")
            case .permanentDelete:
                commands.append("/bin/rm -rf -- \(qSrc)")
            }
        }

        return commands.joined(separator: " && ")
    }

    private func removeArtifactsWithAdminAuth(
        _ entries: [(artifact: AppArtifact, beforeBytes: Int64)],
        mode: DeletionMode
    ) async -> CleanOutcome {
        var validEntries: [(artifact: AppArtifact, beforeBytes: Int64)] = []
        var failures: [(String, String)] = []

        for entry in entries {
            do {
                try validateSafeToRemove(entry.artifact.url, allowThirdPartyAppUninstall: true)
                if fm.fileExists(atPath: entry.artifact.url.path) {
                    validEntries.append(entry)
                }
            } catch {
                failures.append((entry.artifact.name, error.localizedDescription))
            }
        }
        guard !validEntries.isEmpty else {
            return CleanOutcome(reclaimedBytes: 0, succeededCount: 0, failedItems: failures)
        }

        let shellCmd: String
        do {
            shellCmd = try buildElevatedRemovalScript(urls: validEntries.map(\.artifact.url), mode: mode)
        } catch {
            return CleanOutcome(
                reclaimedBytes: 0,
                succeededCount: 0,
                failedItems: validEntries.map { ($0.artifact.name, error.localizedDescription) }
            )
        }

        let appleScriptSource = "do shell script \"\(Self.appleScriptEscape(shellCmd))\" with administrator privileges"

        let scriptResult: (ok: Bool, errorCode: Int, errorMessage: String) = await Task.detached(priority: .userInitiated) {
            var errDict: NSDictionary?
            guard let script = NSAppleScript(source: appleScriptSource) else {
                return (false, -1, "无法初始化 macOS 管理员授权脚本")
            }
            _ = script.executeAndReturnError(&errDict)
            if let err = errDict {
                let code = (err[NSAppleScript.errorNumber] as? Int) ?? -1
                let msg = (err[NSAppleScript.errorMessage] as? String) ?? "管理员授权未完成"
                return (false, code, msg)
            }
            return (true, 0, "")
        }.value

        var reclaimed: Int64 = 0
        var succeeded = 0

        for entry in validEntries {
            let stillExists = fm.fileExists(atPath: entry.artifact.url.path)
            if !stillExists {
                reclaimed += entry.beforeBytes
                succeeded += 1
            } else if scriptResult.errorCode == -128 {
                failures.append((entry.artifact.name, "已取消管理员密码/触控 ID 授权"))
            } else if entry.artifact.url.path.hasPrefix("/Applications/") {
                failures.append((
                    entry.artifact.name,
                    "仍被 macOS 拦截（若刚更新过 CleanLens，请先在「系统设置 → 隐私与安全性 → App 管理」将 CleanLens 开关重新关开一次后重试）：\(scriptResult.errorMessage)"
                ))
            } else {
                failures.append((entry.artifact.name, scriptResult.errorMessage))
            }
        }

        return CleanOutcome(reclaimedBytes: reclaimed, succeededCount: succeeded, failedItems: failures)
    }

    // MARK: - Clean Arbitrary User Files (Large Files / Installers / Space Lens / WeChat Media)

    func cleanFiles(
        _ urls: [(name: String, url: URL, sizeBytes: Int64)],
        mode: DeletionMode,
        allowExternalVolumeMedia: Bool = false,
        onProgress: @Sendable @escaping (CleanProgress) -> Void
    ) async -> CleanOutcome {
        var totalReclaimed: Int64 = 0
        var succeeded = 0
        var failures: [(String, String)] = []

        // Fast-path for Move to Trash when cleaning many files on the SAME APFS volume:
        // Validate every URL first, then batch-stage + ONE Finder trashItem IPC with full rollback safety!
        if mode == .moveToTrash && urls.count >= 6 {
            let stagingBase = fm.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Caches/CleanLensStaging", isDirectory: true)
            try? fm.createDirectory(at: stagingBase, withIntermediateDirectories: true)
            let stagingDev = FastDiskSizer.deviceID(path: stagingBase.path)

            var sameVolumeURLs: [URL] = []
            var crossVolumeEntries: [(name: String, url: URL, sizeBytes: Int64)] = []

            for entry in urls {
                do {
                    try validateSafeToRemove(
                        entry.url,
                        allowThirdPartyAppUninstall: false,
                        allowExternalVolumeMedia: allowExternalVolumeMedia
                    )
                    guard fm.fileExists(atPath: entry.url.path) else { continue }
                    if let sDev = stagingDev, let fDev = FastDiskSizer.deviceID(path: entry.url.path), sDev == fDev {
                        sameVolumeURLs.append(entry.url)
                    } else {
                        crossVolumeEntries.append(entry)
                    }
                } catch {
                    failures.append((entry.name, error.localizedDescription))
                }
            }

            if !sameVolumeURLs.isEmpty && !Task.isCancelled {
                do {
                    let res = try await batchMoveChildrenToTrash(
                        sameVolumeURLs,
                        itemName: "批量清理 \(sameVolumeURLs.count) 个文件",
                        itemIndex: 0,
                        totalItems: max(1, 1 + crossVolumeEntries.count),
                        baseReclaimed: 0,
                        onProgress: onProgress
                    )
                    totalReclaimed += res.movedBytes
                    succeeded += res.movedCount
                    failures.append(contentsOf: res.failures)
                } catch {
                    failures.append(("批量移至废纸篓", error.localizedDescription))
                }
            }

            for (idx, entry) in crossVolumeEntries.enumerated() {
                if Task.isCancelled { break }
                onProgress(CleanProgress(
                    currentItemName: entry.name,
                    subDetail: "正在处理外置卷文件 (\(idx + 1)/\(crossVolumeEntries.count))...",
                    completed: succeeded,
                    total: urls.count,
                    reclaimedSoFar: totalReclaimed
                ))
                do {
                    let freed = try deleteSingleMeasured(
                        entry.url,
                        mode: mode,
                        allowThirdPartyApp: false,
                        allowExternalVolumeMedia: allowExternalVolumeMedia
                    )
                    totalReclaimed += freed
                    succeeded += 1
                } catch {
                    failures.append((entry.name, error.localizedDescription))
                }
            }

            onProgress(CleanProgress(
                currentItemName: Task.isCancelled ? "已取消剩余清理" : "清理完成",
                completed: succeeded,
                total: urls.count,
                reclaimedSoFar: totalReclaimed
            ))
            return CleanOutcome(
                reclaimedBytes: totalReclaimed,
                succeededCount: succeeded,
                failedItems: failures
            )
        }

        for (index, entry) in urls.enumerated() {
            if Task.isCancelled { break }
            onProgress(CleanProgress(
                currentItemName: entry.name,
                completed: index,
                total: urls.count,
                reclaimedSoFar: totalReclaimed
            ))

            do {
                let freed = try deleteSingleMeasured(
                    entry.url,
                    mode: mode,
                    allowThirdPartyApp: false,
                    allowExternalVolumeMedia: allowExternalVolumeMedia
                )
                totalReclaimed += freed
                succeeded += 1
            } catch {
                failures.append((entry.name, error.localizedDescription))
            }
        }

        onProgress(CleanProgress(
            currentItemName: Task.isCancelled ? "已取消剩余清理" : "清理完成",
            completed: succeeded,
            total: urls.count,
            reclaimedSoFar: totalReclaimed
        ))

        return CleanOutcome(
            reclaimedBytes: totalReclaimed,
            succeededCount: succeeded,
            failedItems: failures
        )
    }

    // MARK: - Core Measured Removal Primitives

    private func deleteSingleMeasured(
        _ url: URL,
        mode: DeletionMode,
        allowThirdPartyApp: Bool,
        allowExternalVolumeMedia: Bool = false
    ) throws -> Int64 {
        try validateSafeToRemove(
            url,
            allowThirdPartyAppUninstall: allowThirdPartyApp,
            allowExternalVolumeMedia: allowExternalVolumeMedia
        )
        guard fm.fileExists(atPath: url.path) || FastDiskSizer.isSymbolicLink(path: url.path) else { return 0 }
        let before = FastDiskSizer.measure(url: url).bytes

        if url.path.contains("/Library/LaunchAgents/") {
            unloadLaunchAgentIfNeeded(at: url)
        }

        switch mode {
        case .moveToTrash:
            var resulting: NSURL?
            try fm.trashItem(at: url, resultingItemURL: &resulting)
        case .permanentDelete:
            try fm.removeItem(at: url)
        }
        let after = fm.fileExists(atPath: url.path) ? FastDiskSizer.measure(url: url).bytes : 0
        return max(0, before - after)
    }

    private func deleteArtifactWithSystemFallback(_ url: URL, mode: DeletionMode) async throws -> Int64 {
        try validateSafeToRemove(url, allowThirdPartyAppUninstall: true)
        guard fm.fileExists(atPath: url.path) || FastDiskSizer.isSymbolicLink(path: url.path) else { return 0 }
        let before = FastDiskSizer.measure(url: url).bytes

        do {
            return try deleteSingleMeasured(url, mode: mode, allowThirdPartyApp: true)
        } catch {
            // Fallback for /Applications/*.app owned by root/AppStore: use native Finder recycle
            if mode == .moveToTrash {
                let recycled = await recycleViaFinder(url)
                if recycled {
                    return before
                }
            }
            let nsErr = error as NSError
            let isPerm = (nsErr.domain == NSCocoaErrorDomain && (nsErr.code == NSFileWriteNoPermissionError || nsErr.code == NSFileReadNoPermissionError))
                || (nsErr.domain == NSPOSIXErrorDomain && (nsErr.code == Int(EACCES) || nsErr.code == Int(EPERM)))
            if isPerm && url.path.hasPrefix("/Applications/") {
                throw SafeCleanerError.appManagementRequired(url.lastPathComponent)
            }
            throw error
        }
    }

    private func recycleViaFinder(_ url: URL) async -> Bool {
        await withCheckedContinuation { continuation in
            NSWorkspace.shared.recycle([url]) { resultDict, err in
                let ok = (err == nil) && (resultDict[url] != nil || !FileManager.default.fileExists(atPath: url.path))
                continuation.resume(returning: ok)
            }
        }
    }

    private func deleteSingleWithHeartbeat(
        _ url: URL,
        itemName: String,
        itemIndex: Int,
        totalItems: Int,
        baseReclaimed: Int64,
        initialFreeBytes: Int64,
        mode: DeletionMode,
        allowThirdPartyApp: Bool,
        onProgress: @Sendable @escaping (CleanProgress) -> Void
    ) async throws -> Int64 {
        try validateSafeToRemove(url, allowThirdPartyAppUninstall: allowThirdPartyApp)
        guard fm.fileExists(atPath: url.path) || FastDiskSizer.isSymbolicLink(path: url.path) else { return 0 }
        let before = FastDiskSizer.measure(url: url).bytes

        let heartbeat = Task.detached {
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 450_000_000)
                if Task.isCancelled { break }
                tick += 1
                let liveFree = DiskMetrics.currentDiskStatus().rawFreeBytes
                let liveDelta = max(0, liveFree - initialFreeBytes)
                onProgress(CleanProgress(
                    currentItemName: itemName,
                    subDetail: "正在移除大量文件（已耗时 \(String(format: "%.1f", Double(tick) * 0.45)) 秒）...",
                    completed: itemIndex,
                    total: totalItems,
                    reclaimedSoFar: max(baseReclaimed, liveDelta),
                    liveDiskFreeBytes: liveFree
                ))
            }
        }
        defer { heartbeat.cancel() }

        let freed = try await Task.detached(priority: .userInitiated) {
            let localFM = FileManager.default
            switch mode {
            case .moveToTrash:
                var resulting: NSURL?
                try localFM.trashItem(at: url, resultingItemURL: &resulting)
            case .permanentDelete:
                try localFM.removeItem(at: url)
            }
            let after = localFM.fileExists(atPath: url.path) ? FastDiskSizer.measure(url: url).bytes : 0
            return max(0, before - after)
        }.value
        return freed
    }

    private func deleteContentsLive(
        of dirURL: URL,
        itemName: String,
        itemIndex: Int,
        totalItems: Int,
        baseReclaimed: Int64,
        initialFreeBytes: Int64,
        mode: DeletionMode,
        onProgress: @Sendable @escaping (CleanProgress) -> Void
    ) async throws -> Int64 {
        try validateSafeToRemove(dirURL)

        // CRITICAL SAFETY CHECK: NEVER traverse into a symlinked directory!
        if FastDiskSizer.isSymbolicLink(path: dirURL.path) {
            throw SafeCleanerError.symlinkDirectoryRefused(dirURL.path)
        }
        // If target is actually a regular file (e.g. a single .log file in ~/Library/Logs), delete it directly!
        if FastDiskSizer.isRegularFile(path: dirURL.path) {
            return try deleteSingleMeasured(dirURL, mode: mode, allowThirdPartyApp: false)
        }
        guard FastDiskSizer.isRealDirectory(path: dirURL.path) else { return 0 }

        let children = try fm.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: nil)
        guard !children.isEmpty else { return 0 }

        var validChildren: [URL] = []
        for child in children {
            if (try? validateSafeToRemove(child)) != nil {
                validChildren.append(child)
            }
        }
        guard !validChildren.isEmpty else { return 0 }

        // Fast-path for Move to Trash: atomically rename all same-volume children into ONE staging folder
        // (~milliseconds), then issue ONE single Finder trashItem IPC (with full rollback if trash fails!).
        if mode == .moveToTrash {
            let stagingBase = fm.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Caches/CleanLensStaging", isDirectory: true)
            try? fm.createDirectory(at: stagingBase, withIntermediateDirectories: true)
            let sameDev = FastDiskSizer.deviceID(path: stagingBase.path) == FastDiskSizer.deviceID(path: dirURL.path)
            if sameDev {
                let res = try await batchMoveChildrenToTrash(
                    validChildren,
                    itemName: itemName,
                    itemIndex: itemIndex,
                    totalItems: totalItems,
                    baseReclaimed: baseReclaimed,
                    onProgress: onProgress
                )
                return res.movedBytes
            }
        }

        return try await removeChildrenConcurrently(
            validChildren,
            itemName: itemName,
            itemIndex: itemIndex,
            totalItems: totalItems,
            baseReclaimed: baseReclaimed,
            initialFreeBytes: initialFreeBytes,
            mode: mode,
            onProgress: onProgress
        )
    }

    /// Transactional APFS batch move-to-trash:
    /// 1. Atomically moves each same-volume file into a timestamped staging folder.
    /// 2. Issues ONE `FileManager.trashItem` IPC call for the entire batch folder.
    /// 3. If `trashItem` fails for ANY reason, rolls back EVERY staged file back to its original path so zero files are ever stranded!
    private func batchMoveChildrenToTrash(
        _ children: [URL],
        itemName: String,
        itemIndex: Int,
        totalItems: Int,
        baseReclaimed: Int64,
        onProgress: @Sendable @escaping (CleanProgress) -> Void
    ) async throws -> BatchTrashResult {
        let safeLabel = itemName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .prefix(28)
        let stamp = Int(Date().timeIntervalSince1970)
        let stagingBase = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/CleanLensStaging", isDirectory: true)
        let batchFolder = stagingBase.appendingPathComponent("CleanLens-\(safeLabel)-\(stamp)-\(UUID().uuidString.prefix(4))", isDirectory: true)

        onProgress(CleanProgress(
            currentItemName: itemName,
            subDetail: "正在极速打包 \(children.count) 个项目移至废纸篓...",
            completed: itemIndex,
            total: totalItems,
            reclaimedSoFar: baseReclaimed
        ))

        return try await Task.detached(priority: .userInitiated) {
            let localFM = FileManager.default
            try localFM.createDirectory(at: batchFolder, withIntermediateDirectories: true)

            var movedPairs: [(original: URL, staged: URL, bytes: Int64)] = []
            var failures: [(String, String)] = []
            var movedBytes: Int64 = 0

            for (idx, child) in children.enumerated() {
                if Task.isCancelled { break }
                let childSize = FastDiskSizer.measure(url: child).bytes
                var dest = batchFolder.appendingPathComponent(child.lastPathComponent)
                if localFM.fileExists(atPath: dest.path) {
                    dest = batchFolder.appendingPathComponent("\(idx)-\(child.lastPathComponent)")
                }
                do {
                    try localFM.moveItem(at: child, to: dest)
                    movedPairs.append((original: child, staged: dest, bytes: childSize))
                    movedBytes += childSize
                } catch {
                    failures.append((child.lastPathComponent, error.localizedDescription))
                }
            }

            guard !movedPairs.isEmpty else {
                try? localFM.removeItem(at: batchFolder)
                return BatchTrashResult(movedBytes: 0, movedCount: 0, failures: failures)
            }

            onProgress(CleanProgress(
                currentItemName: itemName,
                subDetail: "正在移入废纸篓（\(ByteFmt.string(movedBytes))）...",
                completed: itemIndex,
                total: totalItems,
                reclaimedSoFar: baseReclaimed + movedBytes
            ))

            do {
                var resulting: NSURL?
                try localFM.trashItem(at: batchFolder, resultingItemURL: &resulting)
                return BatchTrashResult(movedBytes: movedBytes, movedCount: movedPairs.count, failures: failures)
            } catch {
                // ATOMIC ROLLBACK: restore every staged item back to its original path!
                for pair in movedPairs.reversed() {
                    if !localFM.fileExists(atPath: pair.original.path) {
                        try? localFM.moveItem(at: pair.staged, to: pair.original)
                    }
                }
                try? localFM.removeItem(at: batchFolder)
                throw error
            }
        }.value
    }

    private func emptyTrashDirectoryLive(
        itemIndex: Int,
        totalItems: Int,
        baseReclaimed: Int64,
        initialFreeBytes: Int64,
        onProgress: @Sendable @escaping (CleanProgress) -> Void
    ) async throws -> Int64 {
        let trashURL = URL(fileURLWithPath: "\(homePath)/.Trash")
        try validateSafeToRemove(trashURL, allowTrash: true)
        guard FastDiskSizer.isRealDirectory(path: trashURL.path) else { return 0 }
        let children = try fm.contentsOfDirectory(at: trashURL, includingPropertiesForKeys: nil)
        guard !children.isEmpty else { return 0 }

        return try await removeChildrenConcurrently(
            children,
            itemName: "废纸篓",
            itemIndex: itemIndex,
            totalItems: totalItems,
            baseReclaimed: baseReclaimed,
            initialFreeBytes: initialFreeBytes,
            mode: .permanentDelete,
            onProgress: onProgress
        )
    }

    /// Concurrently deletes child entries across up to 6 APFS worker tasks while streaming live per-child progress
    /// and a 0.45s real-time disk free-space heartbeat so large Trash/Cache directories NEVER look frozen.
    private func removeChildrenConcurrently(
        _ children: [URL],
        itemName: String,
        itemIndex: Int,
        totalItems: Int,
        baseReclaimed: Int64,
        initialFreeBytes: Int64,
        mode: DeletionMode,
        onProgress: @Sendable @escaping (CleanProgress) -> Void
    ) async throws -> Int64 {
        let totalChildren = children.count
        var completedChildren = 0
        var accumulatedBytes: Int64 = 0
        var lastErr: Error?
        var anyOK = false

        let heartbeat = Task.detached {
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 450_000_000)
                if Task.isCancelled { break }
                tick += 1
                let liveFree = DiskMetrics.currentDiskStatus().rawFreeBytes
                let liveDelta = max(0, liveFree - initialFreeBytes)
                onProgress(CleanProgress(
                    currentItemName: itemName,
                    subDetail: "并发清理中（当前磁盘可用 \(ByteFmt.compactGB(liveFree)) · 耗时 \(String(format: "%.0f", Double(tick) * 0.45)) 秒）",
                    completed: itemIndex,
                    total: totalItems,
                    reclaimedSoFar: max(baseReclaimed, liveDelta),
                    liveDiskFreeBytes: liveFree
                ))
            }
        }
        defer { heartbeat.cancel() }

        let maxConcurrency = 6
        var nextIndex = 0

        await withTaskGroup(of: (String, Int64, Error?).self) { group in
            func enqueueOne() {
                guard nextIndex < totalChildren, !Task.isCancelled else { return }
                let child = children[nextIndex]
                nextIndex += 1
                group.addTask(priority: .userInitiated) {
                    let localFM = FileManager.default
                    let sz = FastDiskSizer.measure(url: child).bytes
                    do {
                        switch mode {
                        case .moveToTrash:
                            var res: NSURL?
                            try localFM.trashItem(at: child, resultingItemURL: &res)
                        case .permanentDelete:
                            try localFM.removeItem(at: child)
                        }
                        return (child.lastPathComponent, sz, nil)
                    } catch {
                        return (child.lastPathComponent, 0, error)
                    }
                }
            }

            for _ in 0..<min(maxConcurrency, totalChildren) {
                enqueueOne()
            }

            for await (name, freed, err) in group {
                completedChildren += 1
                if let e = err {
                    lastErr = e
                } else {
                    anyOK = true
                    accumulatedBytes += freed
                }

                let liveFree = DiskMetrics.currentDiskStatus().rawFreeBytes
                let liveDelta = max(0, liveFree - initialFreeBytes)
                onProgress(CleanProgress(
                    currentItemName: itemName,
                    subDetail: "正在清理（\(completedChildren)/\(totalChildren)）：\(name)",
                    completed: itemIndex,
                    total: totalItems,
                    reclaimedSoFar: max(baseReclaimed + accumulatedBytes, liveDelta),
                    liveDiskFreeBytes: liveFree
                ))

                if !Task.isCancelled {
                    enqueueOne()
                }
            }
        }

        if !anyOK && !children.isEmpty, let err = lastErr {
            throw err
        }
        return accumulatedBytes
    }

    private func unloadLaunchAgentIfNeeded(at plistURL: URL) {
        guard plistURL.pathExtension.lowercased() == "plist" else { return }
        let uid = getuid()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["bootout", "gui/\(uid)", plistURL.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let sem = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in sem.signal() }
        do {
            try process.run()
        } catch {
            return
        }
        if sem.wait(timeout: .now() + 5.0) == .timedOut {
            process.terminate()
        }
    }

    /// Validates that a SafeCommandAction contains only safe, allowlisted arguments (never invokes `/bin/sh -c`).
    static func validateSafeCommand(_ action: SafeCommandAction) throws {
        switch action {
        case .ollamaRemoveModel(let model):
            guard SystemDataProbes.isValidOllamaModelName(model) else {
                throw SafeCleanerError.invalidCommand(model)
            }
        case .simctlDeleteUnavailable, .dockerBuilderPrune, .dockerImagePrune:
            break
        case .thinSnapshots(let bytes):
            guard bytes >= 0 else {
                throw SafeCleanerError.invalidCommand("快照目标字节数无效")
            }
        }
    }

    func executeSafeCommand(_ action: SafeCommandAction, fallbackEstimatedBytes: Int64) async throws -> Int64 {
        try Self.validateSafeCommand(action)

        switch action {
        case .ollamaRemoveModel(let model):
            guard let ollamaBin = SystemDataProbes.resolveExecutable([
                "/opt/homebrew/bin/ollama",
                "/usr/local/bin/ollama",
                "/Applications/Ollama.app/Contents/Resources/ollama"
            ]) else {
                throw SafeCleanerError.commandFailed("未在本机找到 ollama 命令")
            }
            let beforeFree = DiskMetrics.currentDiskStatus().rawFreeBytes
            let res = await Self.runAllowlistedProcess(
                executable: ollamaBin,
                arguments: ["rm", model],
                timeoutSeconds: 30.0
            )
            guard res.exitCode == 0 else {
                let err = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                throw SafeCleanerError.commandFailed(err.isEmpty ? "ollama rm 退出码 \(res.exitCode)" : err)
            }
            let afterFree = DiskMetrics.currentDiskStatus().rawFreeBytes
            let delta = max(0, afterFree - beforeFree)
            return delta > 0 ? delta : fallbackEstimatedBytes

        case .simctlDeleteUnavailable:
            guard fm.isExecutableFile(atPath: "/usr/bin/xcrun") else {
                throw SafeCleanerError.commandFailed("未找到 /usr/bin/xcrun")
            }
            let devicesDir = URL(fileURLWithPath: "\(homePath)/Library/Developer/CoreSimulator/Devices")
            let beforeSize = FastDiskSizer.isRealDirectory(path: devicesDir.path)
                ? FastDiskSizer.measure(url: devicesDir).bytes
                : 0
            let res = await Self.runAllowlistedProcess(
                executable: "/usr/bin/xcrun",
                arguments: ["simctl", "delete", "unavailable"],
                timeoutSeconds: 60.0
            )
            guard res.exitCode == 0 else {
                let err = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                throw SafeCleanerError.commandFailed(err.isEmpty ? "simctl 退出码 \(res.exitCode)" : err)
            }
            let afterSize = FastDiskSizer.isRealDirectory(path: devicesDir.path)
                ? FastDiskSizer.measure(url: devicesDir).bytes
                : 0
            let delta = max(0, beforeSize - afterSize)
            return delta > 0 ? delta : fallbackEstimatedBytes

        case .dockerBuilderPrune:
            guard let dockerBin = SystemDataProbes.resolveExecutable([
                "/opt/homebrew/bin/docker",
                "/usr/local/bin/docker",
                "/Applications/Docker.app/Contents/Resources/bin/docker"
            ]) else {
                throw SafeCleanerError.commandFailed("未找到 docker 命令")
            }
            let res = await Self.runAllowlistedProcess(
                executable: dockerBin,
                arguments: ["builder", "prune", "-f"],
                timeoutSeconds: 45.0
            )
            guard res.exitCode == 0 else {
                let err = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                throw SafeCleanerError.commandFailed(err.isEmpty ? "docker builder prune 退出码 \(res.exitCode)" : err)
            }
            let parsed = Self.parseDockerReclaimedSpace(from: res.stdout)
            return parsed > 0 ? parsed : fallbackEstimatedBytes

        case .dockerImagePrune:
            guard let dockerBin = SystemDataProbes.resolveExecutable([
                "/opt/homebrew/bin/docker",
                "/usr/local/bin/docker",
                "/Applications/Docker.app/Contents/Resources/bin/docker"
            ]) else {
                throw SafeCleanerError.commandFailed("未找到 docker 命令")
            }
            let res = await Self.runAllowlistedProcess(
                executable: dockerBin,
                arguments: ["image", "prune", "-f"],
                timeoutSeconds: 45.0
            )
            guard res.exitCode == 0 else {
                let err = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                throw SafeCleanerError.commandFailed(err.isEmpty ? "docker image prune 退出码 \(res.exitCode)" : err)
            }
            let parsed = Self.parseDockerReclaimedSpace(from: res.stdout)
            return parsed > 0 ? parsed : fallbackEstimatedBytes

        case .thinSnapshots(let bytes):
            let result = await thinLocalSnapshotsNow(targetBytes: bytes)
            guard result.ok else {
                throw SafeCleanerError.commandFailed("tmutil thinlocalsnapshots 未返回成功")
            }
            return result.freedBytes > 0 ? result.freedBytes : fallbackEstimatedBytes
        }
    }

    static func parseDockerReclaimedSpace(from stdout: String) -> Int64 {
        for line in stdout.components(separatedBy: .newlines) {
            if let range = line.range(of: "Total reclaimed space:", options: .caseInsensitive) {
                let tail = String(line[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                return SystemDataProbes.parseHumanBytes(tail)
            }
        }
        return 0
    }

    /// Runs `tmutil thinlocalsnapshots / <amount> 4` off-thread with dynamic purge target sizing.
    func thinLocalSnapshotsNow(targetBytes: Int64 = 20_000_000_000) async -> (ok: Bool, freedBytes: Int64) {
        let amount = max(20_000_000_000, targetBytes)
        let beforeFree = DiskMetrics.currentDiskStatus().rawFreeBytes
        let res = await Self.runAllowlistedProcess(
            executable: "/usr/bin/tmutil",
            arguments: ["thinlocalsnapshots", "/", String(amount), "4"],
            timeoutSeconds: 25.0
        )
        guard res.exitCode == 0 else {
            return (false, 0)
        }
        let afterFree = DiskMetrics.currentDiskStatus().rawFreeBytes
        return (true, max(0, afterFree - beforeFree))
    }

    private static func runAllowlistedProcess(
        executable: String,
        arguments: [String],
        timeoutSeconds: Double
    ) async -> (exitCode: Int32, stdout: String, stderr: String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let result = runAllowlistedProcessSync(
                    executable: executable,
                    arguments: arguments,
                    timeoutSeconds: timeoutSeconds
                )
                continuation.resume(returning: result)
            }
        }
    }

    private static func runAllowlistedProcessSync(
        executable: String,
        arguments: [String],
        timeoutSeconds: Double
    ) -> (exitCode: Int32, stdout: String, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let exitSem = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exitSem.signal() }

        do {
            try process.run()
        } catch {
            try? outPipe.fileHandleForReading.close()
            try? outPipe.fileHandleForWriting.close()
            try? errPipe.fileHandleForReading.close()
            try? errPipe.fileHandleForWriting.close()
            return (-1, "", error.localizedDescription)
        }

        final class DataBox: @unchecked Sendable { var data = Data() }
        let outBox = DataBox()
        let errBox = DataBox()
        let readGroup = DispatchGroup()

        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            outBox.data = outPipe.fileHandleForReading.readDataToEndOfFile()
            readGroup.leave()
        }
        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            errBox.data = errPipe.fileHandleForReading.readDataToEndOfFile()
            readGroup.leave()
        }

        if exitSem.wait(timeout: .now() + timeoutSeconds) == .timedOut {
            process.terminate()
            if exitSem.wait(timeout: .now() + 0.25) == .timedOut && process.isRunning {
                kill(process.processIdentifier, SIGKILL)
                _ = exitSem.wait(timeout: .now() + 0.25)
            }
            try? outPipe.fileHandleForReading.close()
            try? errPipe.fileHandleForReading.close()
            _ = readGroup.wait(timeout: .now() + 0.35)
            return (-2, "", "命令执行超时（>\(Int(timeoutSeconds)) 秒）")
        }
        _ = readGroup.wait(timeout: .now() + 1.5)
        try? outPipe.fileHandleForReading.close()
        try? errPipe.fileHandleForReading.close()
        let outStr = String(data: outBox.data, encoding: .utf8) ?? ""
        let errStr = String(data: errBox.data, encoding: .utf8) ?? ""
        return (process.terminationStatus, outStr, errStr)
    }

    // MARK: - History Persistence

    private var historyFileURL: URL {
        let dir = URL(fileURLWithPath: "\(homePath)/Library/Application Support/CleanLens")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("history.json")
    }

    func loadHistory() -> [CleanupRecord] {
        guard let data = try? Data(contentsOf: historyFileURL),
              let records = try? JSONDecoder().decode([CleanupRecord].self, from: data) else {
            return []
        }
        return records.sorted { $0.date > $1.date }
    }

    func appendHistory(_ record: CleanupRecord) -> [CleanupRecord] {
        var existing = loadHistory()
        existing.insert(record, at: 0)
        if existing.count > 100 {
            existing = Array(existing.prefix(100))
        }
        if let encoded = try? JSONEncoder().encode(existing) {
            try? encoded.write(to: historyFileURL, options: .atomic)
        }
        return existing
    }
}
