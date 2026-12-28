import AppKit
import CryptoKit
import Darwin
import Foundation
import SwiftUI

// MARK: - Release Manifest Schema (Served from GitHub Releases CDN `versions.json`)

public struct MacToolsVersionsManifest: Codable, Sendable {
    public let schemaVersion: Int
    public let generatedAt: String
    public let releaseTag: String
    public let releaseURL: String
    public let apps: [String: MacToolsRemoteRelease]

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case generatedAt = "generated_at"
        case releaseTag = "release_tag"
        case releaseURL = "release_url"
        case apps
    }
}

public struct MacToolsRemoteRelease: Codable, Sendable, Equatable {
    public let appBundle: String
    public let version: String
    public let build: Int
    public let minMacOS: Int
    public let dmg: String
    public let downloadURL: String
    public let sha256: String
    public let sizeBytes: Int64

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

    public var versionKey: String { "\(version)+\(build)" }
    public var displayVersion: String { "v\(version) (\(build))" }
}

public enum MacToolsUpdateStatus: Equatable, Sendable {
    case idle
    case checking
    case upToDate(Date)
    case available(MacToolsRemoteRelease, releaseTag: String, releaseURL: String)
    case downloading(MacToolsRemoteRelease, progress: Double, writtenBytes: Int64, totalBytes: Int64)
    case verifying(MacToolsRemoteRelease)
    case installing(MacToolsRemoteRelease, detail: String)
    case failed(String, release: MacToolsRemoteRelease?, releaseURL: String?)

    public var availableRelease: MacToolsRemoteRelease? {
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

    public var isBusy: Bool {
        switch self {
        case .checking, .downloading, .verifying, .installing:
            return true
        default:
            return false
        }
    }
}

// MARK: - Self-Contained Zero-Dependency In-App Updater (Swift 6 Strict-Concurrency Clean)

@MainActor
public final class MacToolsUpdater: ObservableObject {
    public static let repoSlug = "barbara012/mac_tools"
    public nonisolated static let allowedDownloadPrefix = "https://github.com/barbara012/mac_tools/releases/"
    public nonisolated static let manifestURL = URL(string: "https://github.com/barbara012/mac_tools/releases/latest/download/versions.json")!

    public let appID: String
    public let appDisplayName: String
    public let localVersion: String
    public let localBuild: Int

    @Published public var status: MacToolsUpdateStatus = .idle

    public var beforeTerminate: (@MainActor () -> Void)?

    private var activeTask: Task<Void, Never>?
    private var activeDownloadSession: URLSession?
    private var updateWindow: NSWindow?

    private var lastCheckDefaultsKey: String { "MacToolsUpdater.\(appID).lastCheck" }
    private var skippedVersionDefaultsKey: String { "MacToolsUpdater.\(appID).skippedVersion" }

    public init(
        appID: String,
        appDisplayName: String,
        bundle: Bundle = .main
    ) {
        self.appID = appID
        self.appDisplayName = appDisplayName
        self.localVersion = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0"
        let buildRaw = (bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "0"
        self.localBuild = Int(buildRaw) ?? 0
    }

    public var currentDisplayVersion: String {
        "v\(localVersion) (\(localBuild))"
    }

    // MARK: - Standalone Update Window Presentation (Works Safely From Menu Bar Popovers & Main Windows!)

    public func presentUpdateWindow() {
        if let win = updateWindow {
            win.center()
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let host = NSHostingController(rootView: MacToolsUpdateSheet(updater: self, onClose: { [weak self] in
            self?.closeUpdateWindow()
        }))
        let win = NSWindow(contentViewController: host)
        win.title = "\(appDisplayName) 软件更新"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.styleMask = [.titled, .closable, .fullSizeContentView]
        win.isMovableByWindowBackground = true
        win.isReleasedWhenClosed = false
        win.center()
        win.makeKeyAndOrderFront(nil)
        self.updateWindow = win
        NSApp.activate(ignoringOtherApps: true)
    }

    public func closeUpdateWindow() {
        guard !status.isBusy else { return }
        updateWindow?.orderOut(nil)
        updateWindow = nil
    }

    // MARK: - Pure Static Helpers (Swift 6 nonisolated & Unit-Testable)

    public nonisolated static func parseVersionComponents(_ raw: String) -> [Int] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = trimmed.hasPrefix("v") || trimmed.hasPrefix("V") ? String(trimmed.dropFirst()) : trimmed
        let core = stripped.split(separator: "-", maxSplits: 1).first.map(String.init) ?? stripped
        return core.split(separator: ".").map { Int($0) ?? 0 }
    }

    public nonisolated static func compareSemanticVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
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

    public nonisolated static func isUpdateNewer(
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

    public nonisolated static func isCompatibleMacOS(
        minMacOS: Int,
        currentMajor: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    ) -> Bool {
        currentMajor >= minMacOS
    }

    public nonisolated static func isValidDownloadURL(_ raw: String) -> Bool {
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

    public nonisolated static func isValidSHA256(_ hex: String) -> Bool {
        guard hex.count == 64 else { return false }
        return hex.unicodeScalars.allSatisfy { sc in
            (sc.value >= 0x30 && sc.value <= 0x39)
                || (sc.value >= 0x41 && sc.value <= 0x46)
                || (sc.value >= 0x61 && sc.value <= 0x66)
        }
    }

    public nonisolated static func shellSingleQuote(_ value: String) -> String? {
        guard !value.contains("\0") else { return nil }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    public nonisolated static func appleScriptEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    public nonisolated static func resolveInstallTarget(currentBundleURL: URL, expectedBundleName: String) -> URL {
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

    public nonisolated static func buildSwapAndRelaunchScript(
        pid: Int32,
        stagedAppPath: String,
        targetAppPath: String,
        backupAppPath: String,
        workDirPath: String,
        relaunchAfterSwap: Bool = true
    ) -> String? {
        guard let qStaged = shellSingleQuote(stagedAppPath),
              let qTarget = shellSingleQuote(targetAppPath),
              let qBackup = shellSingleQuote(backupAppPath),
              let qWork = shellSingleQuote(workDirPath) else {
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

    public nonisolated static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }

    private nonisolated static func isRealDirectory(path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFDIR
    }

    // MARK: - Background & Manual Version Check

    public func scheduleAutomaticCheck() {
        cleanupStaleUpdateDirectories()
        let lastTs = UserDefaults.standard.double(forKey: lastCheckDefaultsKey)
        let now = Date().timeIntervalSince1970
        guard now - lastTs >= 24 * 3600 else { return }

        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self else { return }
            self.checkForUpdates(manual: false)
        }
    }

    public func checkForUpdates(manual: Bool, openWindow: Bool = false) {
        if openWindow {
            presentUpdateWindow()
        }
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
            req.setValue("\(appID)/\(localVer)", forHTTPHeaderField: "User-Agent")

            do {
                let (data, response) = try await URLSession.shared.data(for: req)
                if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                    if http.statusCode == 404 {
                        if manual {
                            self.status = .upToDate(Date())
                        }
                        return
                    }
                    throw NSError(domain: "MacToolsUpdater", code: http.statusCode, userInfo: [
                        NSLocalizedDescriptionKey: "版本清单请求失败（HTTP \(http.statusCode)）"
                    ])
                }

                let manifest = try JSONDecoder().decode(MacToolsVersionsManifest.self, from: data)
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
                        self.presentUpdateWindow()
                    }
                } else if manual {
                    self.status = .upToDate(Date())
                }
            } catch {
                if manual {
                    self.status = .failed(
                        "检查更新失败：\(error.localizedDescription)",
                        release: nil,
                        releaseURL: "https://github.com/\(Self.repoSlug)/releases/latest"
                    )
                }
            }
        }
    }

    public func skipAvailableUpdate() {
        if let release = status.availableRelease {
            UserDefaults.standard.set(release.versionKey, forKey: skippedVersionDefaultsKey)
        }
        status = .idle
        closeUpdateWindow()
    }

    public func cancelActiveUpdate() {
        activeDownloadSession?.invalidateAndCancel()
        activeDownloadSession = nil
        activeTask?.cancel()
        activeTask = nil
        if case .downloading(let rel, _, _, _) = status {
            status = .available(rel, releaseTag: "latest", releaseURL: "https://github.com/\(Self.repoSlug)/releases/latest")
        }
    }

    // MARK: - In-App 1-Click Download -> SHA-256 Verify -> DMG Extract -> Atomic Replace & Relaunch

    public func downloadAndInstallAvailableUpdate() {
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
                    Task { @MainActor [weak self] in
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
                    throw NSError(domain: "MacToolsUpdater", code: 1001, userInfo: [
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
                        throw NSError(domain: "MacToolsUpdater", code: 1002, userInfo: [
                            NSLocalizedDescriptionKey: "无法生成安全替换脚本"
                        ])
                    }

                    let scriptURL = workDir.appendingPathComponent("apply_update.sh")
                    try Data(script.utf8).write(to: scriptURL, options: .atomic)
                    try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

                    self.beforeTerminate?()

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
                    self.status = .installing(release, detail: "请在系统弹窗中授权替换应用...")
                    guard let script = Self.buildSwapAndRelaunchScript(
                        pid: 0,
                        stagedAppPath: stagedAppURL.path,
                        targetAppPath: targetURL.path,
                        backupAppPath: backupAppURL.path,
                        workDirPath: workDir.path,
                        relaunchAfterSwap: false
                    ) else {
                        throw NSError(domain: "MacToolsUpdater", code: 1002, userInfo: [
                            NSLocalizedDescriptionKey: "无法生成管理员替换脚本"
                        ])
                    }
                    let scriptURL = workDir.appendingPathComponent("apply_update_admin.sh")
                    try Data(script.utf8).write(to: scriptURL, options: .atomic)
                    try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
                    guard let qScript = Self.shellSingleQuote(scriptURL.path) else {
                        throw NSError(domain: "MacToolsUpdater", code: 1002, userInfo: [
                            NSLocalizedDescriptionKey: "替换脚本路径非法"
                        ])
                    }
                    let appleScript = "do shell script \"/bin/sh \(Self.appleScriptEscape(qScript))\" with administrator privileges"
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
                        throw NSError(domain: "MacToolsUpdater", code: 1003, userInfo: [NSLocalizedDescriptionKey: authResult.1])
                    }

                    self.beforeTerminate?()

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

    private func terminateForUpdateRelaunch() {
        updateWindow?.orderOut(nil)
        updateWindow = nil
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
            let delegate = MacToolsDownloadDelegate(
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

    private nonisolated static func computeSHA256(of fileURL: URL) async throws -> String {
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

    public nonisolated static let defaultLocalSigningIdentity = "MacTools Local Signer"

    public nonisolated static func parseCodesignAuthority(from output: String) -> String? {
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("Authority=") {
                let value = String(line.dropFirst("Authority=".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }

    public nonisolated static func parseValidSigningIdentities(from output: String) -> [String] {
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

    public nonisolated static func selectLocalSigningIdentity(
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
                        throw NSError(domain: "MacToolsUpdater", code: 2001, userInfo: [
                            NSLocalizedDescriptionKey: "挂载安装包失败：\(attach.err)"
                        ])
                    }
                    mounted = true

                    let mountedApp = mountDir.appendingPathComponent(appBundleName)
                    guard isRealDirectory(path: mountedApp.path) else {
                        throw NSError(domain: "MacToolsUpdater", code: 2002, userInfo: [
                            NSLocalizedDescriptionKey: "安装包内未找到有效应用：\(appBundleName)"
                        ])
                    }

                    if let expectedID = expectedBundleID, !expectedID.isEmpty {
                        let plistURL = mountedApp.appendingPathComponent("Contents/Info.plist")
                        let actualID = (NSDictionary(contentsOf: plistURL)?["CFBundleIdentifier"] as? String) ?? ""
                        guard actualID == expectedID else {
                            throw NSError(domain: "MacToolsUpdater", code: 2003, userInfo: [
                                NSLocalizedDescriptionKey: "应用签名标识不匹配（期望 \(expectedID)，实际 \(actualID)）"
                            ])
                        }
                    }

                    let cs = runSync("/usr/bin/codesign", ["--verify", "--deep", "--strict", mountedApp.path], timeout: 20)
                    guard cs.code == 0 else {
                        throw NSError(domain: "MacToolsUpdater", code: 2004, userInfo: [
                            NSLocalizedDescriptionKey: "新版本应用包完整性校验失败"
                        ])
                    }

                    try fm.createDirectory(at: stagedAppURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                    let copyRes = runSync("/usr/bin/ditto", [mountedApp.path, stagedAppURL.path], timeout: 45)
                    guard copyRes.code == 0 else {
                        throw NSError(domain: "MacToolsUpdater", code: 2005, userInfo: [
                            NSLocalizedDescriptionKey: "解包新版本应用失败：\(copyRes.err)"
                        ])
                    }
                    _ = runSync("/usr/bin/xattr", ["-cr", stagedAppURL.path], timeout: 10)

                    // Preserve local signing identity (e.g. "MacTools Local Signer") when present in Keychain
                    // so macOS TCC permissions (Accessibility, Full Disk Access, Calendars) survive in-app updates.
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
                                throw NSError(domain: "MacToolsUpdater", code: 2005, userInfo: [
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

private final class MacToolsDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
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
            finish(.failure(NSError(domain: "MacToolsUpdater", code: http.statusCode, userInfo: [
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

// MARK: - Adaptive Apple Pro Update Sheet / Window View

public struct MacToolsUpdateSheet: View {
    @ObservedObject var updater: MacToolsUpdater
    let onClose: () -> Void
    @Environment(\.colorScheme) private var scheme

    private var green: Color { Color(red: 0.188, green: 0.820, blue: 0.345) }
    private var greenFill: Color { Color(red: 0.157, green: 0.718, blue: 0.318) }
    private var amber: Color { Color(red: 0.996, green: 0.608, blue: 0.165) }

    private var surfaceBg: Color {
        scheme == .dark ? Color(red: 0.130, green: 0.130, blue: 0.141) : Color(nsColor: .windowBackgroundColor)
    }

    private var cardBg: Color {
        scheme == .dark ? Color(red: 0.165, green: 0.165, blue: 0.178) : Color.black.opacity(0.045)
    }

    private var controlBg: Color {
        scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.065)
    }

    private var dockBg: Color {
        scheme == .dark ? Color(red: 0.106, green: 0.106, blue: 0.114) : Color.black.opacity(0.03)
    }

    public init(updater: MacToolsUpdater, onClose: @escaping () -> Void) {
        self.updater = updater
        self.onClose = onClose
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(green.opacity(0.14))
                        .frame(width: 38, height: 38)
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(green)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(headerTitle)
                        .font(.system(size: 15.5, weight: .bold, design: .rounded))
                    Text("\(updater.appDisplayName) 当前 \(updater.currentDisplayVersion)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 26)
            .padding(.bottom, 14)

            VStack(alignment: .leading, spacing: 12) {
                switch updater.status {
                case .idle, .checking:
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small).tint(green)
                        Text("正在从 GitHub Releases 检查最新版本...")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(cardBg))

                case .upToDate:
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(green)
                        Text("当前已是最新版本")
                            .font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(cardBg))

                case .available(let release, let releaseTag, _):
                    releaseCard(release, releaseTag: releaseTag)
                    Text("点击后将在应用内静默下载、校验 SHA-256 指纹、解除隔离属性并原子替换重启。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                case .downloading(let release, let progress, let written, let total):
                    releaseCard(release, releaseTag: nil)
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text("正在下载 \(release.dmg)...")
                                .font(.caption.weight(.medium))
                            Spacer()
                            Text("\(MacToolsUpdater.formatBytes(written)) / \(MacToolsUpdater.formatBytes(total))  (\(Int(progress * 100))%)")
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(green)
                        }
                        ProgressView(value: progress)
                            .tint(green)
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(cardBg))

                case .verifying(let release):
                    releaseCard(release, releaseTag: nil)
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small).tint(green)
                        Text("正在校验安装包 SHA-256 指纹...")
                            .font(.caption.weight(.medium))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(cardBg))

                case .installing(let release, let detail):
                    releaseCard(release, releaseTag: nil)
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small).tint(green)
                        Text(detail)
                            .font(.caption.weight(.medium))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(cardBg))

                case .failed(let message, let release, _):
                    if let release {
                        releaseCard(release, releaseTag: nil)
                    }
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(amber)
                            .padding(.top, 2)
                        Text(message)
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(amber.opacity(0.13)))
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)

            Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.5)

            HStack(spacing: 10) {
                footerButtons
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(dockBg)
        }
        .frame(width: 450)
        .background(surfaceBg)
    }

    private var headerTitle: String {
        switch updater.status {
        case .available(let r, _, _): return "发现新版本 \(r.displayVersion)"
        case .downloading: return "正在下载更新"
        case .verifying: return "正在校验安装包"
        case .installing: return "正在替换并重启"
        case .upToDate: return "软件更新"
        case .failed: return "更新遇到问题"
        case .idle, .checking: return "检查软件更新"
        }
    }

    private func releaseCard(_ release: MacToolsRemoteRelease, releaseTag: String?) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("目标版本").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(release.displayVersion)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(green)
                if let tag = releaseTag, !tag.isEmpty, tag != "latest" {
                    Text(tag)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(controlBg))
                }
            }
            HStack {
                Text("安装包").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("\(release.dmg) · \(MacToolsUpdater.formatBytes(release.sizeBytes))")
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
            }
            HStack {
                Text("SHA-256").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("\(release.sha256.prefix(12))…\(release.sha256.suffix(8))")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(cardBg))
    }

    @ViewBuilder
    private var footerButtons: some View {
        switch updater.status {
        case .available(_, _, let releaseURL):
            Button("忽略此版本") { updater.skipAvailableUpdate() }
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 11)
                .padding(.vertical, 6.5)
                .background(Capsule().fill(controlBg))

            if let url = URL(string: releaseURL) {
                Button("查看说明") { NSWorkspace.shared.open(url) }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6.5)
                    .background(Capsule().fill(controlBg))
            }

            Spacer()

            Button {
                updater.downloadAndInstallAvailableUpdate()
            } label: {
                Label("一键下载并更新", systemImage: "arrow.down.circle.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(greenFill))
            }
            .buttonStyle(.plain)

        case .downloading:
            Spacer()
            Button("取消下载") { updater.cancelActiveUpdate() }
                .buttonStyle(.plain)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 6.5)
                .background(Capsule().fill(controlBg))

        case .verifying, .installing, .checking:
            Spacer()
            Text("请稍候，完成后将自动重启")
                .font(.caption2)
                .foregroundStyle(.secondary)

        case .failed(_, let release, let releaseURL):
            if let raw = releaseURL, let url = URL(string: raw) {
                Button("前往 Release") { NSWorkspace.shared.open(url) }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6.5)
                    .background(Capsule().fill(controlBg))
            }
            Spacer()
            Button("关闭") { onClose() }
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 6.5)
                .background(Capsule().fill(controlBg))
            Button("重试") {
                if let release, let urlStr = releaseURL {
                    updater.status = .available(release, releaseTag: "latest", releaseURL: urlStr)
                    updater.downloadAndInstallAvailableUpdate()
                } else {
                    updater.checkForUpdates(manual: true)
                }
            }
            .buttonStyle(.plain)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 15)
            .padding(.vertical, 6.5)
            .background(Capsule().fill(greenFill))

        case .idle, .upToDate:
            Spacer()
            Button("重新检查") { updater.checkForUpdates(manual: true) }
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6.5)
                .background(Capsule().fill(controlBg))
            Button("完成") { onClose() }
                .buttonStyle(.plain)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 15)
                .padding(.vertical, 6.5)
                .background(Capsule().fill(controlBg))
        }
    }
}
