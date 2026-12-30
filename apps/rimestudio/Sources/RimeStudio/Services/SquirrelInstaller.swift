import AppKit
import Carbon
import CryptoKit
import Foundation
import RimeStudioCore
import SwiftUI

enum SquirrelInstallStatus: Equatable {
    case idle
    case checking
    case upToDate(localVersion: String, latest: SquirrelOfficialRelease)
    case available(latest: SquirrelOfficialRelease, isFirstInstall: Bool)
    case downloading(latest: SquirrelOfficialRelease, progress: Double, writtenBytes: Int64, totalBytes: Int64)
    case verifying(latest: SquirrelOfficialRelease, detail: String)
    case installing(latest: SquirrelOfficialRelease, detail: String)
    case waitingManualInstaller(latest: SquirrelOfficialRelease, pkgURL: URL)
    case completed(latest: SquirrelOfficialRelease, wasUpgrade: Bool, inputSourceEnabled: Bool)
    case failed(String, latest: SquirrelOfficialRelease?)

    var isBusy: Bool {
        switch self {
        case .checking, .downloading, .verifying, .installing:
            return true
        default:
            return false
        }
    }

    var availableRelease: SquirrelOfficialRelease? {
        switch self {
        case .available(let r, _),
             .downloading(let r, _, _, _),
             .verifying(let r, _),
             .installing(let r, _),
             .waitingManualInstaller(let r, _),
             .completed(let r, _, _):
            return r
        case .failed(_, let r):
            return r
        case .upToDate(_, let r):
            return r
        default:
            return nil
        }
    }

    var hasActionableUpdate: Bool {
        if case .available(_, let isFirstInstall) = self {
            return !isFirstInstall
        }
        return false
    }
}

/// Manages official Squirrel (`rime/squirrel`) release checks, verified `.pkg` download/install/upgrade,
/// and macOS Carbon TIS input-source registration/detection.
@MainActor
final class SquirrelInstaller: ObservableObject {
    static let shared = SquirrelInstaller()

    @Published var status: SquirrelInstallStatus = .idle
    @Published var latestRelease: SquirrelOfficialRelease?
    @Published var isInputSourceEnabled: Bool = false
    @Published var isPresentingSheet: Bool = false
    @Published var lastDownloadedPkgURL: URL?

    private var activeTask: Task<Void, Never>?
    private var activeDownloadSession: URLSession?
    private let lastCheckKey = "RimeStudio.SquirrelInstaller.lastCheck"

    private init() {
        isInputSourceEnabled = Self.querySquirrelInputSourceEnabled()
        cleanupStaleInstallerDirs()
    }

    // MARK: - Carbon TIS Input Source Detection & Activation

    @discardableResult
    func refreshInputSourceStatus() -> Bool {
        let enabled = Self.querySquirrelInputSourceEnabled()
        isInputSourceEnabled = enabled
        return enabled
    }

    nonisolated static func querySquirrelInputSourceEnabled() -> Bool {
        guard let list = TISCreateInputSourceList(nil, true)?.takeRetainedValue() as? [TISInputSource] else {
            return false
        }
        for src in list {
            guard let idPtr = TISGetInputSourceProperty(src, kTISPropertyInputSourceID) else { continue }
            let id = Unmanaged<CFString>.fromOpaque(idPtr).takeUnretainedValue() as String
            guard id == "im.rime.inputmethod.Squirrel"
                || id.hasPrefix("im.rime.inputmethod.Squirrel.") else {
                continue
            }
            if let enabledPtr = TISGetInputSourceProperty(src, kTISPropertyInputSourceIsEnabled) {
                let enabled = CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(enabledPtr).takeUnretainedValue())
                if enabled {
                    return true
                }
            }
        }
        return false
    }

    /// Registers `/Library/Input Methods/Squirrel.app` with TIS and attempts to enable the Squirrel input source.
    @discardableResult
    func tryEnableSquirrelInputSource(appURL: URL = URL(fileURLWithPath: "/Library/Input Methods/Squirrel.app")) -> Bool {
        if FileManager.default.fileExists(atPath: appURL.path) {
            _ = TISRegisterInputSource(appURL as CFURL)
        }
        guard let list = TISCreateInputSourceList(nil, true)?.takeRetainedValue() as? [TISInputSource] else {
            return refreshInputSourceStatus()
        }

        // Prefer enabling the primary bundle ID and Simplified Chinese input mode if present
        let preferredIDs: Set<String> = [
            "im.rime.inputmethod.Squirrel",
            "im.rime.inputmethod.Squirrel.Hans"
        ]
        for src in list {
            guard let idPtr = TISGetInputSourceProperty(src, kTISPropertyInputSourceID) else { continue }
            let id = Unmanaged<CFString>.fromOpaque(idPtr).takeUnretainedValue() as String
            if preferredIDs.contains(id) {
                _ = TISEnableInputSource(src)
            }
        }
        // Fallback: enable any Squirrel subtype if the preferred ones weren't found
        if !Self.querySquirrelInputSourceEnabled() {
            for src in list {
                guard let idPtr = TISGetInputSourceProperty(src, kTISPropertyInputSourceID) else { continue }
                let id = Unmanaged<CFString>.fromOpaque(idPtr).takeUnretainedValue() as String
                if id.hasPrefix("im.rime.inputmethod.Squirrel") {
                    _ = TISEnableInputSource(src)
                }
            }
        }
        return refreshInputSourceStatus()
    }

    func openKeyboardInputSourcesSettings() {
        let urls = [
            "x-apple.systempreferences:com.apple.Keyboard-Settings.extension",
            "x-apple.systempreferences:com.apple.preference.keyboard"
        ]
        for raw in urls {
            if let url = URL(string: raw), NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    // MARK: - Release Checking

    func scheduleInitialCheck(isInstalled: Bool, localVersion: String) {
        refreshInputSourceStatus()
        if !isInstalled {
            // Immediately discover latest Squirrel installer for brand-new users
            checkLatestRelease(isInstalled: false, localVersion: "", manual: false)
            return
        }
        let lastTs = UserDefaults.standard.double(forKey: lastCheckKey)
        if Date().timeIntervalSince1970 - lastTs >= 24 * 3600 {
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                guard let self else { return }
                self.checkLatestRelease(isInstalled: isInstalled, localVersion: localVersion, manual: false)
            }
        }
    }

    func openSheetAndCheck(isInstalled: Bool, localVersion: String) {
        isPresentingSheet = true
        refreshInputSourceStatus()
        if !status.isBusy {
            checkLatestRelease(isInstalled: isInstalled, localVersion: localVersion, manual: true)
        }
    }

    func checkLatestRelease(isInstalled: Bool, localVersion: String, manual: Bool) {
        guard !status.isBusy else { return }
        if manual || !isInstalled {
            status = .checking
        }

        activeTask = Task { [weak self] in
            guard let self else { return }
            do {
                let release = try await Self.fetchLatestOfficialRelease()
                self.latestRelease = release
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: self.lastCheckKey)

                if !isInstalled {
                    self.status = .available(latest: release, isFirstInstall: true)
                } else if SquirrelReleaseHelper.isNewerVersion(local: localVersion, remote: release.version) {
                    self.status = .available(latest: release, isFirstInstall: false)
                } else if manual || self.isPresentingSheet {
                    self.status = .upToDate(localVersion: localVersion, latest: release)
                } else {
                    self.status = .idle
                }
            } catch {
                if manual || !isInstalled || self.isPresentingSheet {
                    self.status = .failed("检查鼠须管官方版本失败：\(error.localizedDescription)", latest: self.latestRelease)
                }
            }
        }
    }

    func cancelActiveOperation(isInstalled: Bool) {
        activeDownloadSession?.invalidateAndCancel()
        activeDownloadSession = nil
        activeTask?.cancel()
        activeTask = nil
        if let release = latestRelease {
            status = .available(latest: release, isFirstInstall: !isInstalled)
        } else {
            status = .idle
        }
    }

    // MARK: - Verified Download & Installation

    func downloadAndInstall(
        release: SquirrelOfficialRelease,
        isUpgrade: Bool,
        openInteractiveInstaller: Bool = false,
        onCompleteReload: @escaping @MainActor () -> Void
    ) {
        guard !status.isBusy else { return }
        guard SquirrelReleaseHelper.isValidOfficialPkgURL(release.downloadURL),
              let dlURL = URL(string: release.downloadURL) else {
            status = .failed("安装包地址未通过官方仓库安全白名单校验", latest: release)
            return
        }

        status = .downloading(latest: release, progress: 0.0, writtenBytes: 0, totalBytes: max(release.sizeBytes, 1))

        activeTask = Task { [weak self] in
            guard let self else { return }
            let fm = FileManager.default
            let workDir = fm.temporaryDirectory
                .appendingPathComponent("RimeStudio-Squirrel-\(UUID().uuidString)", isDirectory: true)
            let pkgDest = workDir.appendingPathComponent(release.assetName)

            do {
                try fm.createDirectory(at: workDir, withIntermediateDirectories: true)

                // 1. Download official .pkg with real-time progress
                try await self.downloadFile(from: dlURL, to: pkgDest, expectedBytes: release.sizeBytes) { [weak self] written, total in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        let denom = max(1, total > 0 ? total : release.sizeBytes)
                        let pct = min(1.0, max(0.0, Double(written) / Double(denom)))
                        self.status = .downloading(latest: release, progress: pct, writtenBytes: written, totalBytes: denom)
                    }
                }
                if Task.isCancelled {
                    try? fm.removeItem(at: workDir)
                    return
                }

                // 2. Verify SHA-256 fingerprint (when provided by GitHub API digest)
                if let expectedSHA = release.sha256 {
                    self.status = .verifying(latest: release, detail: "正在校验官方安装包 SHA-256 指纹…")
                    let actualSHA = try await Self.computeSHA256(of: pkgDest)
                    guard actualSHA.lowercased() == expectedSHA.lowercased() else {
                        throw NSError(domain: "SquirrelInstaller", code: 1001, userInfo: [
                            NSLocalizedDescriptionKey: "安装包 SHA-256 校验失败，已中止安装"
                        ])
                    }
                }

                // 3. Verify Apple Developer Installer Signature via pkgutil
                self.status = .verifying(latest: release, detail: "正在校验 Apple 开发者安装包签名…")
                let sigCheck = await Self.checkPkgSignature(at: pkgDest)
                guard sigCheck.valid else {
                    throw NSError(domain: "SquirrelInstaller", code: 1002, userInfo: [
                        NSLocalizedDescriptionKey: "官方安装包签名校验未通过：\(sigCheck.detail)"
                    ])
                }

                self.lastDownloadedPkgURL = pkgDest

                // 4a. Interactive macOS Installer.app path (optional user choice)
                if openInteractiveInstaller {
                    NSWorkspace.shared.open(pkgDest)
                    self.status = .waitingManualInstaller(latest: release, pkgURL: pkgDest)
                    return
                }

                // 4b. Seamless 1-click privileged pkg install via `installer -pkg ... -target /`
                try await self.runPrivilegedPkgInstall(
                    pkgURL: pkgDest,
                    release: release,
                    isUpgrade: isUpgrade,
                    cleanupDir: workDir,
                    onCompleteReload: onCompleteReload
                )
            } catch {
                if self.lastDownloadedPkgURL == nil {
                    try? fm.removeItem(at: workDir)
                }
                self.status = .failed(error.localizedDescription, latest: release)
            }
        }
    }

    /// Re-attempts privileged installation using an already-downloaded & verified `.pkg` (no re-download).
    func retryInstallFromCachedPkg(
        release: SquirrelOfficialRelease,
        isUpgrade: Bool,
        onCompleteReload: @escaping @MainActor () -> Void
    ) {
        guard let pkgURL = lastDownloadedPkgURL,
              FileManager.default.fileExists(atPath: pkgURL.path) else {
            downloadAndInstall(release: release, isUpgrade: isUpgrade, onCompleteReload: onCompleteReload)
            return
        }
        let workDir = pkgURL.deletingLastPathComponent()
        activeTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.runPrivilegedPkgInstall(
                    pkgURL: pkgURL,
                    release: release,
                    isUpgrade: isUpgrade,
                    cleanupDir: workDir,
                    onCompleteReload: onCompleteReload
                )
            } catch {
                self.status = .failed(error.localizedDescription, latest: release)
            }
        }
    }

    func openCachedPkgInSystemInstaller(release: SquirrelOfficialRelease) {
        guard let pkgURL = lastDownloadedPkgURL,
              FileManager.default.fileExists(atPath: pkgURL.path) else { return }
        NSWorkspace.shared.open(pkgURL)
        status = .waitingManualInstaller(latest: release, pkgURL: pkgURL)
    }

    func confirmManualInstallFinished(
        release: SquirrelOfficialRelease,
        wasUpgrade: Bool,
        onCompleteReload: @escaping @MainActor () -> Void
    ) {
        onCompleteReload()
        let enabled = tryEnableSquirrelInputSource()
        if let cached = lastDownloadedPkgURL {
            try? FileManager.default.removeItem(at: cached.deletingLastPathComponent())
            lastDownloadedPkgURL = nil
        }
        let installedNow = FileManager.default.fileExists(atPath: "/Library/Input Methods/Squirrel.app")
        if installedNow {
            status = .completed(latest: release, wasUpgrade: wasUpgrade, inputSourceEnabled: enabled)
        } else {
            status = .failed("尚未在 /Library/Input Methods/ 检测到 Squirrel.app，请确认安装向导已完成。", latest: release)
        }
    }

    // MARK: - Private Network, Verification & Execution

    private func runPrivilegedPkgInstall(
        pkgURL: URL,
        release: SquirrelOfficialRelease,
        isUpgrade: Bool,
        cleanupDir: URL,
        onCompleteReload: @escaping @MainActor () -> Void
    ) async throws {
        status = .installing(latest: release, detail: "请在系统弹窗中通过触控 ID 或密码授权安装鼠须管…")
        guard let appleScript = SquirrelReleaseHelper.buildPkgInstallAppleScript(pkgPath: pkgURL.path) else {
            throw NSError(domain: "SquirrelInstaller", code: 1003, userInfo: [
                NSLocalizedDescriptionKey: "无法生成安全的安装包命令行"
            ])
        }

        let authResult: (Bool, String) = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                var errDict: NSDictionary?
                guard let sc = NSAppleScript(source: appleScript) else {
                    cont.resume(returning: (false, "无法初始化系统管理员授权"))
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
            throw NSError(domain: "SquirrelInstaller", code: 1004, userInfo: [
                NSLocalizedDescriptionKey: authResult.1
            ])
        }

        status = .installing(latest: release, detail: "正在注册输入法并刷新配置环境…")
        try? FileManager.default.removeItem(at: cleanupDir)
        lastDownloadedPkgURL = nil

        let enabled = tryEnableSquirrelInputSource()
        onCompleteReload()
        status = .completed(latest: release, wasUpgrade: isUpgrade, inputSourceEnabled: enabled)
    }

    private nonisolated static func fetchLatestOfficialRelease() async throws -> SquirrelOfficialRelease {
        var req = URLRequest(url: SquirrelReleaseHelper.latestAPIURL)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 14
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("RimeStudio/1.0", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 200,
               let parsed = SquirrelReleaseHelper.parseGitHubReleaseJSON(data) {
                return parsed
            }
            // Fallback for GitHub REST API anonymous rate limits (403/429)
            if http.statusCode == 403 || http.statusCode == 429 {
                return try await fetchFallbackViaWebRedirect()
            }
            throw NSError(domain: "SquirrelInstaller", code: http.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "GitHub 接口返回异常（HTTP \(http.statusCode)）"
            ])
        }
        throw NSError(domain: "SquirrelInstaller", code: -1, userInfo: [
            NSLocalizedDescriptionKey: "无法解析鼠须管官方版本信息"
        ])
    }

    private nonisolated static func fetchFallbackViaWebRedirect() async throws -> SquirrelOfficialRelease {
        var req = URLRequest(url: SquirrelReleaseHelper.latestWebURL)
        req.httpMethod = "HEAD"
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 12
        req.setValue("RimeStudio/1.0", forHTTPHeaderField: "User-Agent")

        let (_, response) = try await URLSession.shared.data(for: req)
        if let finalURL = response.url,
           let parsed = SquirrelReleaseHelper.parseFallbackRedirectURL(finalURL) {
            return parsed
        }
        throw NSError(domain: "SquirrelInstaller", code: 429, userInfo: [
            NSLocalizedDescriptionKey: "GitHub API 限流且回退地址解析失败，请稍后重试或前往官网下载"
        ])
    }

    private func downloadFile(
        from url: URL,
        to destination: URL,
        expectedBytes: Int64,
        onProgress: @Sendable @escaping (Int64, Int64) -> Void
    ) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let delegate = SquirrelPkgDownloadDelegate(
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
            session.downloadTask(with: url).resume()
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
                    let hex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
                    continuation.resume(returning: hex)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private nonisolated static func checkPkgSignature(at pkgURL: URL) async -> (valid: Bool, detail: String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/sbin/pkgutil")
                proc.arguments = ["--check-signature", pkgURL.path]
                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe
                do {
                    try proc.run()
                    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    proc.waitUntilExit()
                    let stdout = String(data: outData, encoding: .utf8) ?? ""
                    let stderr = String(data: errData, encoding: .utf8) ?? ""
                    let ok = proc.terminationStatus == 0 && SquirrelReleaseHelper.isValidPkgSignatureOutput(stdout)
                    let summary = (stdout.isEmpty ? stderr : stdout)
                        .components(separatedBy: .newlines)
                        .prefix(2)
                        .joined(separator: " ")
                    continuation.resume(returning: (ok, summary))
                } catch {
                    continuation.resume(returning: (false, error.localizedDescription))
                }
            }
        }
    }

    private func cleanupStaleInstallerDirs() {
        let tmpDir = FileManager.default.temporaryDirectory
        DispatchQueue.global(qos: .utility).async {
            let fm = FileManager.default
            guard let items = try? fm.contentsOfDirectory(
                at: tmpDir,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: []
            ) else { return }
            let cutoff = Date().addingTimeInterval(-3600)
            for item in items where item.lastPathComponent.hasPrefix("RimeStudio-Squirrel-") {
                let mod = (try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                if mod < cutoff {
                    try? fm.removeItem(at: item)
                }
            }
        }
    }
}

private final class SquirrelPkgDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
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
            finish(.failure(NSError(domain: "SquirrelInstaller", code: http.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "下载鼠须管安装包失败（HTTP \(http.statusCode)）"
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
