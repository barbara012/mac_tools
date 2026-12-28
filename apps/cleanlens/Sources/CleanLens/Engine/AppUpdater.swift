import AppKit
import CryptoKit
import Darwin
import Foundation

// MARK: - Release Manifest Schema (Served from GitHub Releases CDN `versions.json`)

struct VersionsManifest: Codable, Sendable {
    let schemaVersion: Int
    let generatedAt: String
    let releaseTag: String
    let releaseURL: String
    let apps: [String: RemoteAppRelease]

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case generatedAt = "generated_at"
        case releaseTag = "release_tag"
        case releaseURL = "release_url"
        case apps
    }
}

struct RemoteAppRelease: Codable, Sendable, Equatable {
    let appBundle: String
    let version: String
    let build: Int
    let minMacOS: Int
    let dmg: String
    let downloadURL: String
    let sha256: String
    let sizeBytes: Int64

    enum CodingKeys: String, CodingKey {
        case appBundle = "app_bundle"
        case version
        case build
        case minMacOS = "min_macos"
        case dmg
        case downloadURL = "download_url"
        case sha256
        case sizeBytes = "size_bytes"
    }

    var versionKey: String { "\(version)+\(build)" }
    var displayVersion: String { "v\(version) (\(build))" }
}

enum UpdateStatus: Equatable {
    case idle
    case checking
    case upToDate(Date)
    case available(RemoteAppRelease, releaseTag: String, releaseURL: String)
    case downloading(RemoteAppRelease, progress: Double, writtenBytes: Int64, totalBytes: Int64)
    case verifying(RemoteAppRelease)
    case installing(RemoteAppRelease, detail: String)
    case failed(String, release: RemoteAppRelease?, releaseURL: String?)

    var availableRelease: RemoteAppRelease? {
        switch self {
        case .available(let r, _, _),
             .downloading(let r, _, _, _),
             .verifying(let r),
             .installing(let r, _):
            return r
        case .failed(_, let r, _):
            return r
        default:
            return nil
        }
    }

    var isBusy: Bool {
        switch self {
        case .checking, .downloading, .verifying, .installing:
            return true
        default:
            return false
        }
    }
}

// MARK: - Lightweight Zero-Dependency Native Self-Updater

@MainActor
final class AppUpdater: ObservableObject {
    static let repoSlug = "barbara012/mac_tools"
    static let allowedDownloadPrefix = "https://github.com/barbara012/mac_tools/releases/"
    static let manifestURL = URL(string: "https://github.com/barbara012/mac_tools/releases/latest/download/versions.json")!

    let appID: String
    let localVersion: String
    let localBuild: Int

    @Published var status: UpdateStatus = .idle
    @Published var showUpdateSheet: Bool = false

    private var activeTask: Task<Void, Never>?
    private var activeDownloadSession: URLSession?

    private var lastCheckDefaultsKey: String { "MacToolsUpdater.\(appID).lastCheck" }
    private var skippedVersionDefaultsKey: String { "MacToolsUpdater.\(appID).skippedVersion" }

    init(
        appID: String,
        bundle: Bundle = .main
    ) {
        self.appID = appID
        self.localVersion = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0"
        let buildRaw = (bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "0"
        self.localBuild = Int(buildRaw) ?? 0
    }

    var currentDisplayVersion: String {
        "v\(localVersion) (\(localBuild))"
    }

    // MARK: - Pure Static Helpers (Unit-Testable)

    static func parseVersionComponents(_ raw: String) -> [Int] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = trimmed.hasPrefix("v") || trimmed.hasPrefix("V") ? String(trimmed.dropFirst()) : trimmed
        let core = stripped.split(separator: "-", maxSplits: 1).first.map(String.init) ?? stripped
        return core.split(separator: ".").map { Int($0) ?? 0 }
    }

    static func compareSemanticVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let a = parseVersionComponents(lhs)
        let b = parseVersionComponents(rhs)
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av < bv { return .orderedAscending }
            if av > bv { return .orderedDescending }
        }
        return .orderedSame
    }

    static func isUpdateNewer(
        localVersion: String,
        localBuild: Int,
        remoteVersion: String,
        remoteBuild: Int
    ) -> Bool {
        switch compareSemanticVersions(remoteVersion, localVersion) {
        case .orderedDescending:
            return true
        case .orderedAscending:
            return false
        case .orderedSame:
            return remoteBuild > localBuild
        }
    }

    static func isCompatibleMacOS(
        minMacOS: Int,
        currentMajor: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    ) -> Bool {
        currentMajor >= minMacOS
    }

    static func isValidDownloadURL(_ raw: String) -> Bool {
        guard raw.hasPrefix(allowedDownloadPrefix),
              !raw.contains(".."),
              let url = URL(string: raw),
              url.scheme == "https",
              url.host?.lowercased() == "github.com",
              url.lastPathComponent.lowercased().hasSuffix(".dmg") else {
            return false
        }
        return true
    }

    static func isValidSHA256(_ hex: String) -> Bool {
        guard hex.count == 64 else { return false }
        return hex.unicodeScalars.allSatisfy { sc in
            (sc.value >= 0x30 && sc.value <= 0x39)
                || (sc.value >= 0x41 && sc.value <= 0x46)
                || (sc.value >= 0x61 && sc.value <= 0x66)
        }
    }

    static func resolveInstallTarget(currentBundleURL: URL, expectedBundleName: String) -> URL {
        let path = currentBundleURL.standardizedFileURL.path
        let isRealApp = currentBundleURL.pathExtension.lowercased() == "app"
        let isTranslocated = path.contains("/AppTranslocation/")
        let isMountedVolume = path.hasPrefix("/Volumes/")
        let isDevBuildDir = path.contains("/.build/") || path.contains("/dist/")
        if isRealApp && !isTranslocated && !isMountedVolume && !isDevBuildDir {
            return currentBundleURL.standardizedFileURL
        }
        return URL(fileURLWithPath: "/Applications/\(expectedBundleName)")
    }

    static func buildSwapAndRelaunchScript(
        pid: Int32,
        stagedAppPath: String,
        targetAppPath: String,
        backupAppPath: String,
        workDirPath: String,
        relaunchAfterSwap: Bool = true
    ) -> String? {
        guard let qStaged = SafeCleaner.shellSingleQuote(stagedAppPath),
              let qTarget = SafeCleaner.shellSingleQuote(targetAppPath),
              let qBackup = SafeCleaner.shellSingleQuote(backupAppPath),
              let qWork = SafeCleaner.shellSingleQuote(workDirPath) else {
            return nil
        }

        var lines: [String] = [
            "#!/bin/sh",
            "set -u"
        ]
        if pid > 0 {
            lines.append("i=0")
            lines.append("while /bin/kill -0 \(pid) 2>/dev/null && [ \"$i\" -lt 60 ]; do")
            lines.append("  /bin/sleep 0.15")
            lines.append("  i=$((i + 1))")
            lines.append("done")
            lines.append("if /bin/kill -0 \(pid) 2>/dev/null; then")
            lines.append("  /bin/kill -TERM \(pid) 2>/dev/null || true")
            lines.append("  /bin/sleep 0.4")
            lines.append("fi")
        }
        lines.append("HAD_BACKUP=0")
        lines.append("if [ -e \(qTarget) ]; then")
        lines.append("  /bin/rm -rf \(qBackup)")
        lines.append("  if /bin/mv -f \(qTarget) \(qBackup); then")
        lines.append("    HAD_BACKUP=1")
        lines.append("  else")
        lines.append("    exit 1")
        lines.append("  fi")
        lines.append("fi")
        lines.append("if ! (/bin/mv -f \(qStaged) \(qTarget) 2>/dev/null || /usr/bin/ditto \(qStaged) \(qTarget)); then")
        lines.append("  if [ \"$HAD_BACKUP\" -eq 1 ]; then")
        lines.append("    /bin/rm -rf \(qTarget)")
        lines.append("    /bin/mv -f \(qBackup) \(qTarget) || true")
        lines.append("  fi")
        lines.append("  exit 1")
        lines.append("fi")
        lines.append("/usr/bin/xattr -cr \(qTarget) 2>/dev/null || true")
        if relaunchAfterSwap {
            lines.append("/usr/bin/open \(qTarget)")
        }
        lines.append("/bin/rm -rf \(qWork) 2>/dev/null || true")
        lines.append("if [ -e \(qWork) ]; then /bin/sleep 1; /bin/rm -rf \(qWork) 2>/dev/null || true; fi")
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Background & Manual Version Check

    func scheduleAutomaticCheck() {
        cleanupStaleUpdateDirectories()
        let lastTs = UserDefaults.standard.double(forKey: lastCheckDefaultsKey)
        let now = Date().timeIntervalSince1970
        guard now - lastTs >= 24 * 3600 else { return }

        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard let self else { return }
            self.checkForUpdates(manual: false)
        }
    }

    func checkForUpdates(manual: Bool) {
        guard !status.isBusy else { return }
        if manual {
            status = .checking
        }

        let appID = self.appID
        let localVer = self.localVersion
        let localBld = self.localBuild
        let skippedKey = UserDefaults.standard.string(forKey: skippedVersionDefaultsKey)

        activeTask = Task { [weak self] in
            guard let self else { return }
            var req = URLRequest(url: Self.manifestURL)
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.timeoutInterval = 12
            req.setValue("CleanLens/\(localVer)", forHTTPHeaderField: "User-Agent")

            do {
                let (data, response) = try await URLSession.shared.data(for: req)
                if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                    if http.statusCode == 404 {
                        if manual {
                            self.status = .upToDate(Date())
                        }
                        return
                    }
                    throw NSError(domain: "AppUpdater", code: http.statusCode, userInfo: [
                        NSLocalizedDescriptionKey: "版本清单请求失败（HTTP \(http.statusCode)）"
                    ])
                }

                let manifest = try JSONDecoder().decode(VersionsManifest.self, from: data)
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: self.lastCheckDefaultsKey)

                guard let remote = manifest.apps[appID] else {
                    if manual { self.status = .upToDate(Date()) }
                    return
                }

                let isNewer = Self.isUpdateNewer(
                    localVersion: localVer,
                    localBuild: localBld,
                    remoteVersion: remote.version,
                    remoteBuild: remote.build
                )
                let compatible = Self.isCompatibleMacOS(minMacOS: remote.minMacOS)
                let valid = Self.isValidDownloadURL(remote.downloadURL) && Self.isValidSHA256(remote.sha256)

                if isNewer && compatible && valid {
                    if !manual && skippedKey == remote.versionKey {
                        return
                    }
                    self.status = .available(remote, releaseTag: manifest.releaseTag, releaseURL: manifest.releaseURL)
                    if manual {
                        self.showUpdateSheet = true
                    }
                } else if manual {
                    self.status = .upToDate(Date())
                }
            } catch {
                if manual {
                    self.status = .failed("检查更新失败：\(error.localizedDescription)", release: nil, releaseURL: "https://github.com/\(Self.repoSlug)/releases/latest")
                }
            }
        }
    }

    func skipAvailableUpdate() {
        if let release = status.availableRelease {
            UserDefaults.standard.set(release.versionKey, forKey: skippedVersionDefaultsKey)
        }
        status = .idle
        showUpdateSheet = false
    }

    func cancelActiveUpdate() {
        activeDownloadSession?.invalidateAndCancel()
        activeDownloadSession = nil
        activeTask?.cancel()
        activeTask = nil
        if case .downloading(let rel, _, _, _) = status {
            status = .available(rel, releaseTag: "latest", releaseURL: "https://github.com/\(Self.repoSlug)/releases/latest")
        }
    }

    // MARK: - In-App 1-Click Download -> SHA-256 Verify -> DMG Extract -> Atomic Replace & Relaunch

    func downloadAndInstallAvailableUpdate() {
        guard case .available(let release, _, let releaseURL) = status else { return }
        guard Self.isValidDownloadURL(release.downloadURL),
              Self.isValidSHA256(release.sha256),
              let dlURL = URL(string: release.downloadURL) else {
            status = .failed("更新链接或校验指纹未通过安全白名单校验", release: release, releaseURL: releaseURL)
            return
        }

        let targetURL = Self.resolveInstallTarget(
            currentBundleURL: Bundle.main.bundleURL,
            expectedBundleName: release.appBundle
        )
        let expectedBundleID = Bundle.main.bundleIdentifier

        status = .downloading(release, progress: 0.0, writtenBytes: 0, totalBytes: release.sizeBytes)

        activeTask = Task { [weak self] in
            guard let self else { return }
            let fm = FileManager.default
            let workDir = fm.temporaryDirectory
                .appendingPathComponent("MacToolsUpdate-\(self.appID)-\(UUID().uuidString)", isDirectory: true)
            let dmgDest = workDir.appendingPathComponent(release.dmg)
            let mountDir = workDir.appendingPathComponent("mount", isDirectory: true)
            let stagedDir = workDir.appendingPathComponent("staged", isDirectory: true)
            let backupDir = workDir.appendingPathComponent("backup", isDirectory: true)

            do {
                try fm.createDirectory(at: workDir, withIntermediateDirectories: true)

                // 1. Download DMG with live progress
                try await self.downloadFile(from: dlURL, to: dmgDest, expectedBytes: release.sizeBytes) { [weak self] written, total in
                    Task { @MainActor in
                        guard let self else { return }
                        let denom = max(1, total > 0 ? total : release.sizeBytes)
                        let pct = min(1.0, max(0.0, Double(written) / Double(denom)))
                        self.status = .downloading(release, progress: pct, writtenBytes: written, totalBytes: denom)
                    }
                }
                if Task.isCancelled {
                    try? fm.removeItem(at: workDir)
                    return
                }

                // 2. Verify SHA-256 integrity
                self.status = .verifying(release)
                let computedSHA = try await Self.computeSHA256(of: dmgDest)
                guard computedSHA.lowercased() == release.sha256.lowercased() else {
                    throw NSError(domain: "AppUpdater", code: 1001, userInfo: [
                        NSLocalizedDescriptionKey: "安装包 SHA-256 校验不匹配，已中止更新"
                    ])
                }

                // 3. Mount DMG & stage verified .app bundle
                self.status = .installing(release, detail: "正在挂载并校验新版本应用包...")
                let stagedAppURL = stagedDir.appendingPathComponent(release.appBundle)
                try await Self.extractAndVerifyApp(
                    dmgURL: dmgDest,
                    mountDir: mountDir,
                    appBundleName: release.appBundle,
                    stagedAppURL: stagedAppURL,
                    expectedBundleID: expectedBundleID,
                    currentBundleURL: Bundle.main.bundleURL
                )

                // 4. Atomic replace & relaunch
                let parentDir = targetURL.deletingLastPathComponent()
                let isWritable = fm.isWritableFile(atPath: parentDir.path)
                    && (!fm.fileExists(atPath: targetURL.path) || fm.isWritableFile(atPath: targetURL.path))
                let backupAppURL = backupDir.appendingPathComponent(release.appBundle)
                try fm.createDirectory(at: backupDir, withIntermediateDirectories: true)

                if isWritable {
                    self.status = .installing(release, detail: "正在替换应用并重启...")
                    guard let script = Self.buildSwapAndRelaunchScript(
                        pid: getpid(),
                        stagedAppPath: stagedAppURL.path,
                        targetAppPath: targetURL.path,
                        backupAppPath: backupAppURL.path,
                        workDirPath: workDir.path,
                        relaunchAfterSwap: true
                    ) else {
                        throw NSError(domain: "AppUpdater", code: 1002, userInfo: [
                            NSLocalizedDescriptionKey: "无法生成安全替换脚本"
                        ])
                    }

                    let scriptURL = workDir.appendingPathComponent("apply_update.sh")
                    try Data(script.utf8).write(to: scriptURL, options: .atomic)
                    try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

                    let launcher = Process()
                    launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
                    launcher.arguments = [scriptURL.path]
                    launcher.standardInput = FileHandle.nullDevice
                    launcher.standardOutput = FileHandle.nullDevice
                    launcher.standardError = FileHandle.nullDevice
                    try launcher.run()

                    try? await Task.sleep(nanoseconds: 180_000_000)
                    self.terminateForUpdateRelaunch()
                } else {
                    // Multi-user / root-owned /Applications fallback: single native Touch ID / Admin prompt
                    self.status = .installing(release, detail: "请在系统弹窗中授权替换 /Applications 应用...")
                    guard let script = Self.buildSwapAndRelaunchScript(
                        pid: 0,
                        stagedAppPath: stagedAppURL.path,
                        targetAppPath: targetURL.path,
                        backupAppPath: backupAppURL.path,
                        workDirPath: workDir.path,
                        relaunchAfterSwap: false
                    ) else {
                        throw NSError(domain: "AppUpdater", code: 1002, userInfo: [
                            NSLocalizedDescriptionKey: "无法生成管理员替换脚本"
                        ])
                    }
                    let scriptURL = workDir.appendingPathComponent("apply_update_admin.sh")
                    try Data(script.utf8).write(to: scriptURL, options: .atomic)
                    try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
                    guard let qScript = SafeCleaner.shellSingleQuote(scriptURL.path) else {
                        throw NSError(domain: "AppUpdater", code: 1002, userInfo: [
                            NSLocalizedDescriptionKey: "替换脚本路径非法"
                        ])
                    }
                    let appleScript = "do shell script \"/bin/sh \(SafeCleaner.appleScriptEscape(qScript))\" with administrator privileges"
                    let authResult: (Bool, String) = await withCheckedContinuation { cont in
                        DispatchQueue.global(qos: .userInitiated).async {
                            var errDict: NSDictionary?
                            guard let sc = NSAppleScript(source: appleScript) else {
                                cont.resume(returning: (false, "无法初始化管理员授权"))
                                return
                            }
                            _ = sc.executeAndReturnError(&errDict)
                            if let err = errDict {
                                let msg = (err[NSAppleScript.errorMessage] as? String) ?? "已取消管理员授权"
                                cont.resume(returning: (false, msg))
                            } else {
                                cont.resume(returning: (true, ""))
                            }
                        }
                    }
                    guard authResult.0 else {
                        throw NSError(domain: "AppUpdater", code: 1003, userInfo: [NSLocalizedDescriptionKey: authResult.1])
                    }

                    let relaunch = Process()
                    relaunch.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                    relaunch.arguments = ["-n", targetURL.path]
                    try? relaunch.run()
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    self.terminateForUpdateRelaunch()
                }
            } catch {
                try? fm.removeItem(at: workDir)
                self.status = .failed(error.localizedDescription, release: release, releaseURL: releaseURL)
            }
        }
    }

    /// Dismisses any attached modal sheets (which otherwise block `NSApp.terminate(nil)` on macOS)
    /// and guarantees process exit so the helper script can swap and relaunch the updated bundle cleanly.
    private func terminateForUpdateRelaunch() {
        showUpdateSheet = false
        for win in NSApp.windows {
            if let sheet = win.attachedSheet {
                win.endSheet(sheet)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            NSApp.terminate(nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
            Darwin.exit(0)
        }
    }

    private func cleanupStaleUpdateDirectories() {
        let prefix = "MacToolsUpdate-\(appID)-"
        let tmpDir = FileManager.default.temporaryDirectory
        DispatchQueue.global(qos: .utility).async {
            let fm = FileManager.default
            guard let items = try? fm.contentsOfDirectory(
                at: tmpDir,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: []
            ) else { return }
            let cutoff = Date().addingTimeInterval(-3600)
            for item in items where item.lastPathComponent.hasPrefix(prefix) {
                let mod = (try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                if mod < cutoff {
                    try? fm.removeItem(at: item)
                }
            }
        }
    }

    // MARK: - Private Download, Hashing & DMG Extraction

    private func downloadFile(
        from url: URL,
        to destination: URL,
        expectedBytes: Int64,
        onProgress: @Sendable @escaping (Int64, Int64) -> Void
    ) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let delegate = DownloadDelegateBox(
                destination: destination,
                expectedBytes: expectedBytes,
                onProgress: onProgress,
                onFinish: { result in
                    continuation.resume(with: result)
                }
            )
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 30
            config.timeoutIntervalForResource = 300
            let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
            self.activeDownloadSession = session
            let task = session.downloadTask(with: url)
            task.resume()
        }
        activeDownloadSession?.finishTasksAndInvalidate()
        activeDownloadSession = nil
    }

    private static func computeSHA256(of fileURL: URL) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let handle = try FileHandle(forReadingFrom: fileURL)
                    defer { try? handle.close() }
                    var hasher = SHA256()
                    while true {
                        let chunk = try handle.read(upToCount: 65_536) ?? Data()
                        if chunk.isEmpty { break }
                        hasher.update(data: chunk)
                    }
                    let digest = hasher.finalize()
                    let hex = digest.map { String(format: "%02x", $0) }.joined()
                    continuation.resume(returning: hex)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    nonisolated static let defaultLocalSigningIdentity = "MacTools Local Signer"

    nonisolated static func parseCodesignAuthority(from output: String) -> String? {
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("Authority=") {
                let value = String(line.dropFirst("Authority=".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }

    nonisolated static func parseValidSigningIdentities(from output: String) -> [String] {
        // Reject expired/revoked/not-yet-valid certs while explicitly allowing local self-signed
        // certificates marked CSSMERR_TP_NOT_TRUSTED (such as "MacTools Local Signer"), whose leaf
        // certificate hash satisfies macOS Designated Requirements and preserves TCC across updates.
        let unusableErrors = [
            "CSSMERR_TP_CERT_EXPIRED",
            "CSSMERR_TP_CERT_REVOKED",
            "CSSMERR_TP_CERT_NOT_VALID_YET",
            "CSSMERR_TP_CERT_SUSPENDED"
        ]
        var result: [String] = []
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let firstQuote = line.firstIndex(of: "\""),
                  let lastQuote = line.lastIndex(of: "\""),
                  firstQuote < lastQuote else {
                continue
            }
            if unusableErrors.contains(where: { line.contains($0) }) { continue }
            let name = String(line[line.index(after: firstQuote)..<lastQuote]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty && !result.contains(name) {
                result.append(name)
            }
        }
        return result
    }

    nonisolated static func selectLocalSigningIdentity(
        currentAuthority: String?,
        validIdentities: [String],
        preferredIdentity: String = defaultLocalSigningIdentity
    ) -> String? {
        if let current = currentAuthority?.trimmingCharacters(in: .whitespacesAndNewlines),
           !current.isEmpty,
           validIdentities.contains(current) {
            return current
        }
        if validIdentities.contains(preferredIdentity) {
            return preferredIdentity
        }
        return nil
    }

    private nonisolated static func extractAndVerifyApp(
        dmgURL: URL,
        mountDir: URL,
        appBundleName: String,
        stagedAppURL: URL,
        expectedBundleID: String?,
        currentBundleURL: URL
    ) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let fm = FileManager.default
                var mounted = false
                defer {
                    if mounted {
                        _ = runSync("/usr/bin/hdiutil", ["detach", mountDir.path, "-force", "-quiet"], timeout: 15)
                    }
                    try? fm.removeItem(at: mountDir)
                }

                do {
                    try fm.createDirectory(at: mountDir, withIntermediateDirectories: true)
                    let attach = runSync(
                        "/usr/bin/hdiutil",
                        ["attach", dmgURL.path, "-nobrowse", "-readonly", "-mountpoint", mountDir.path, "-quiet"],
                        timeout: 30
                    )
                    guard attach.code == 0 else {
                        throw NSError(domain: "AppUpdater", code: 2001, userInfo: [
                            NSLocalizedDescriptionKey: "挂载安装包失败：\(attach.err)"
                        ])
                    }
                    mounted = true

                    let mountedApp = mountDir.appendingPathComponent(appBundleName)
                    guard FastDiskSizer.isRealDirectory(path: mountedApp.path) else {
                        throw NSError(domain: "AppUpdater", code: 2002, userInfo: [
                            NSLocalizedDescriptionKey: "安装包内未找到有效应用：\(appBundleName)"
                        ])
                    }

                    // Verify Bundle Identifier matches the running application
                    if let expectedID = expectedBundleID, !expectedID.isEmpty {
                        let plistURL = mountedApp.appendingPathComponent("Contents/Info.plist")
                        let actualID = (NSDictionary(contentsOf: plistURL)?["CFBundleIdentifier"] as? String) ?? ""
                        guard actualID == expectedID else {
                            throw NSError(domain: "AppUpdater", code: 2003, userInfo: [
                                NSLocalizedDescriptionKey: "应用签名标识不匹配（期望 \(expectedID)，实际 \(actualID)）"
                            ])
                        }
                    }

                    // Verify bundle code signature integrity
                    let cs = runSync("/usr/bin/codesign", ["--verify", "--deep", "--strict", mountedApp.path], timeout: 20)
                    guard cs.code == 0 else {
                        throw NSError(domain: "AppUpdater", code: 2004, userInfo: [
                            NSLocalizedDescriptionKey: "新版本应用包完整性校验失败"
                        ])
                    }

                    try fm.createDirectory(at: stagedAppURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                    let copyRes = runSync("/usr/bin/ditto", [mountedApp.path, stagedAppURL.path], timeout: 45)
                    guard copyRes.code == 0 else {
                        throw NSError(domain: "AppUpdater", code: 2005, userInfo: [
                            NSLocalizedDescriptionKey: "解包新版本应用失败：\(copyRes.err)"
                        ])
                    }
                    _ = runSync("/usr/bin/xattr", ["-cr", stagedAppURL.path], timeout: 10)

                    // Preserve local signing identity (e.g. "MacTools Local Signer") when present in Keychain
                    // so macOS TCC permissions (Full Disk Access, Accessibility, Calendars) survive in-app updates.
                    // Omit `-v` so local self-signed certificates (CSSMERR_TP_NOT_TRUSTED) are still discovered.
                    let curSig = runSyncOutput("/usr/bin/codesign", ["-dv", "--verbose=2", currentBundleURL.path], timeout: 8)
                    let curAuthority = parseCodesignAuthority(from: curSig.err)
                    let secOut = runSyncOutput("/usr/bin/security", ["find-identity", "-p", "codesigning"], timeout: 8)
                    let validIdentities = secOut.code == 0 ? parseValidSigningIdentities(from: secOut.out) : []
                    if let localIdentity = selectLocalSigningIdentity(
                        currentAuthority: curAuthority,
                        validIdentities: validIdentities
                    ) {
                        let signRes = runSync("/usr/bin/codesign", ["--force", "--deep", "--sign", localIdentity, stagedAppURL.path], timeout: 30)
                        let verifyOK = signRes.code == 0
                            && runSync("/usr/bin/codesign", ["--verify", "--deep", "--strict", stagedAppURL.path], timeout: 20).code == 0
                        if !verifyOK {
                            try? fm.removeItem(at: stagedAppURL)
                            let fallbackCopy = runSync("/usr/bin/ditto", [mountedApp.path, stagedAppURL.path], timeout: 45)
                            guard fallbackCopy.code == 0 else {
                                throw NSError(domain: "AppUpdater", code: 2005, userInfo: [
                                    NSLocalizedDescriptionKey: "恢复新版本应用失败：\(fallbackCopy.err)"
                                ])
                            }
                            _ = runSync("/usr/bin/xattr", ["-cr", stagedAppURL.path], timeout: 10)
                        }
                    }

                    continuation.resume(returning: ())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private nonisolated static func runSyncOutput(
        _ executable: String,
        _ arguments: [String],
        timeout: Double
    ) -> (code: Int32, out: String, err: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe

        let sem = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in sem.signal() }
        do {
            try p.run()
        } catch {
            try? outPipe.fileHandleForReading.close()
            try? outPipe.fileHandleForWriting.close()
            try? errPipe.fileHandleForReading.close()
            try? errPipe.fileHandleForWriting.close()
            return (-1, "", error.localizedDescription)
        }

        final class Box: @unchecked Sendable { var data = Data() }
        let outBox = Box()
        let errBox = Box()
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

        if sem.wait(timeout: .now() + timeout) == .timedOut {
            p.terminate()
            if sem.wait(timeout: .now() + 0.25) == .timedOut && p.isRunning {
                kill(p.processIdentifier, SIGKILL)
                _ = sem.wait(timeout: .now() + 0.25)
            }
            try? outPipe.fileHandleForReading.close()
            try? errPipe.fileHandleForReading.close()
            _ = readGroup.wait(timeout: .now() + 0.25)
            return (-2, "", "执行超时")
        }
        _ = readGroup.wait(timeout: .now() + 1.0)
        try? outPipe.fileHandleForReading.close()
        try? errPipe.fileHandleForReading.close()
        let outText = String(data: outBox.data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let errText = String(data: errBox.data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (p.terminationStatus, outText, errText)
    }

    private nonisolated static func runSync(_ executable: String, _ arguments: [String], timeout: Double) -> (code: Int32, err: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        let errPipe = Pipe()
        p.standardOutput = FileHandle.nullDevice
        p.standardError = errPipe

        let sem = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in sem.signal() }
        do {
            try p.run()
        } catch {
            try? errPipe.fileHandleForReading.close()
            try? errPipe.fileHandleForWriting.close()
            return (-1, error.localizedDescription)
        }

        final class Box: @unchecked Sendable { var data = Data() }
        let box = Box()
        let readSem = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            box.data = errPipe.fileHandleForReading.readDataToEndOfFile()
            readSem.signal()
        }

        if sem.wait(timeout: .now() + timeout) == .timedOut {
            p.terminate()
            if sem.wait(timeout: .now() + 0.25) == .timedOut && p.isRunning {
                kill(p.processIdentifier, SIGKILL)
                _ = sem.wait(timeout: .now() + 0.25)
            }
            try? errPipe.fileHandleForReading.close()
            _ = readSem.wait(timeout: .now() + 0.25)
            return (-2, "执行超时")
        }
        _ = readSem.wait(timeout: .now() + 1.0)
        try? errPipe.fileHandleForReading.close()
        let errText = String(data: box.data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (p.terminationStatus, errText)
    }
}

// MARK: - Native Streaming Download Delegate

private final class DownloadDelegateBox: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let expectedBytes: Int64
    private let onProgress: @Sendable (Int64, Int64) -> Void
    private let lock = NSLock()
    private var completion: ((Result<Void, Error>) -> Void)?

    init(
        destination: URL,
        expectedBytes: Int64,
        onProgress: @Sendable @escaping (Int64, Int64) -> Void,
        onFinish: @escaping (Result<Void, Error>) -> Void
    ) {
        self.destination = destination
        self.expectedBytes = expectedBytes
        self.onProgress = onProgress
        self.completion = onFinish
    }

    private func finish(_ result: Result<Void, Error>) {
        lock.lock()
        let cb = completion
        completion = nil
        lock.unlock()
        cb?(result)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : expectedBytes
        onProgress(totalBytesWritten, total)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, http.statusCode != 200 {
            finish(.failure(NSError(domain: "AppUpdater", code: http.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "下载安装包失败（HTTP \(http.statusCode)）"
            ])))
            return
        }
        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.moveItem(at: location, to: destination)
            finish(.success(()))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let err = error {
            finish(.failure(err))
        }
    }
}
