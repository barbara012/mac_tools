import AppKit
import Foundation
import RimeStudioCore

struct InstalledMacApp: Identifiable, Hashable, Sendable {
    var id: String { bundleID }
    let bundleID: String
    let name: String
    let path: String
    let isRunning: Bool
}

enum SquirrelBridge {
    /// Triggers Squirrel deployment (`Squirrel --reload`) on a background queue.
    static func deploy(executableURL: URL) async throws -> String {
        if FileManager.default.isExecutableFile(atPath: executableURL.path) {
            let result = try await runProcess(executableURL.path, arguments: ["--reload"])
            if result.exitCode == 0 {
                return result.output.isEmpty ? "已通知鼠须管重新部署" : result.output
            }
        }
        // Fallback: native DistributedNotificationCenter trigger supported by Squirrel
        await MainActor.run {
            DistributedNotificationCenter.default().postNotificationName(
                NSNotification.Name("SquirrelReloadNotification"),
                object: nil
            )
        }
        return "已发送重新部署通知至鼠须管"
    }

    /// Triggers Squirrel user-data sync (`Squirrel --sync`).
    static func syncUserData(executableURL: URL) async throws -> String {
        if FileManager.default.isExecutableFile(atPath: executableURL.path) {
            let result = try await runProcess(executableURL.path, arguments: ["--sync"])
            if result.exitCode == 0 {
                return result.output.isEmpty ? "已触发用户词库同步" : result.output
            }
        }
        await MainActor.run {
            DistributedNotificationCenter.default().postNotificationName(
                NSNotification.Name("SquirrelSyncNotification"),
                object: nil
            )
        }
        return "已发送用户数据同步通知"
    }

    /// Safely installs or updates iDvel/rime-ice (雾凇拼音) into `userDir` via pure HTTPS archive
    /// (zero git / Xcode Command Line Tools dependency), preserving all user custom YAMLs & userdb.
    static func installOrUpdateRimeIce(
        into userDir: URL,
        onLog: @escaping @Sendable (String) -> Void
    ) async throws {
        let fm = FileManager.default
        let staging = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("rimestudio-rime-ice-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }

        let archiveURL = URL(string: "https://github.com/iDvel/rime-ice/archive/refs/heads/main.zip")!
        onLog("正在从 GitHub 下载 雾凇拼音 (iDvel/rime-ice) 官方归档（无需 git）…")
        let repoRoot = try await downloadAndExtractGitHubArchive(url: archiveURL, into: staging)
        onLog("下载解压完成，正在安全合并方案、词典与 OpenCC 资源（保留个人 custom 配置与用户词库）…")

        try fm.createDirectory(at: userDir, withIntermediateDirectories: true)

        let protectedNames: Set<String> = [
            "squirrel.custom.yaml",
            "default.custom.yaml",
            "installation.yaml",
            "user.yaml",
            "sync",
            "build",
            ".git",
            ".github"
        ]
        let allowedExtensions: Set<String> = ["yaml", "lua", "txt", "json"]
        let allowedFolders: Set<String> = ["cn_dicts", "en_dicts", "opencc", "lua", "others"]

        let items = try fm.contentsOfDirectory(at: repoRoot, includingPropertiesForKeys: [.isDirectoryKey])
        var copiedCount = 0

        for src in items {
            let name = src.lastPathComponent
            if name.hasPrefix(".") || protectedNames.contains(name) || name.hasSuffix(".userdb") {
                continue
            }
            let isDir = (try? src.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let dst = userDir.appendingPathComponent(name)

            if isDir {
                guard allowedFolders.contains(name) else { continue }
                if fm.fileExists(atPath: dst.path) {
                    try fm.removeItem(at: dst)
                }
                try fm.copyItem(at: src, to: dst)
                copiedCount += 1
                onLog("  已更新目录：\(name)/")
            } else {
                let ext = src.pathExtension.lowercased()
                guard allowedExtensions.contains(ext) else { continue }
                let data = try Data(contentsOf: src)
                try data.write(to: dst, options: .atomic)
                copiedCount += 1
            }
        }

        onLog("共安全同步 \(copiedCount) 个雾凇拼音方案与词库条目。")
    }

    /// Safely installs official `rime/rime-wubi` (五笔86 / 五笔·拼音混输 / 五笔·简入繁出) together with
    /// its required dependency `rime/rime-pinyin-simp` (袖珍简化字拼音), preserving all existing schemas & custom configs.
    static func installOrUpdateWubiPinyin(
        into userDir: URL,
        onLog: @escaping @Sendable (String) -> Void
    ) async throws {
        let fm = FileManager.default
        let staging = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("rimestudio-wubi-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }

        try fm.createDirectory(at: userDir, withIntermediateDirectories: true)

        // 1. Official rime/rime-wubi (wubi86, wubi_pinyin, wubi_trad + wubi86.dict.yaml)
        let wubiURL = URL(string: "https://github.com/rime/rime-wubi/archive/refs/heads/master.zip")!
        onLog("1/2 正在下载官方五笔86与五笔·拼音混输方案 (rime/rime-wubi)…")
        let wubiRoot = try await downloadAndExtractGitHubArchive(
            url: wubiURL,
            into: staging.appendingPathComponent("wubi", isDirectory: true)
        )
        let wubiFiles = try copyYAMLFiles(from: wubiRoot, into: userDir)
        onLog("  已安装：\(wubiFiles.joined(separator: "、"))")

        // 2. Official rime/rime-pinyin-simp (required dependency for wubi_pinyin & reverse lookup)
        let pinyinSimpURL = URL(string: "https://github.com/rime/rime-pinyin-simp/archive/refs/heads/master.zip")!
        onLog("2/2 正在自动补齐依赖词库：袖珍简化字拼音 (rime/rime-pinyin-simp)…")
        let simpRoot = try await downloadAndExtractGitHubArchive(
            url: pinyinSimpURL,
            into: staging.appendingPathComponent("pinyin-simp", isDirectory: true)
        )
        let simpFiles = try copyYAMLFiles(from: simpRoot, into: userDir)
        onLog("  已安装：\(simpFiles.joined(separator: "、"))")

        onLog("五笔86 + 五笔·拼音混输全部依赖已就绪（未改动原有个人配置与雾凇词库）。")
    }

    private static func copyYAMLFiles(from sourceDir: URL, into userDir: URL) throws -> [String] {
        let fm = FileManager.default
        let protectedNames: Set<String> = [
            "squirrel.custom.yaml",
            "default.custom.yaml",
            "installation.yaml",
            "user.yaml",
            "default.yaml",
            "squirrel.yaml"
        ]
        let items = try fm.contentsOfDirectory(at: sourceDir, includingPropertiesForKeys: [.isRegularFileKey])
        var copied: [String] = []
        for src in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = src.lastPathComponent
            guard name.lowercased().hasSuffix(".yaml"),
                  !protectedNames.contains(name),
                  !name.hasSuffix(".custom.yaml") else { continue }
            let isFile = (try? src.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
            guard isFile else { continue }
            let data = try Data(contentsOf: src)
            try data.write(to: userDir.appendingPathComponent(name), options: .atomic)
            copied.append(name)
        }
        return copied
    }

    private static func downloadAndExtractGitHubArchive(url: URL, into dir: URL) async throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let zipPath = dir.appendingPathComponent("archive.zip")
        let extractDir = dir.appendingPathComponent("extracted", isDirectory: true)
        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)

        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 90
        req.setValue("RimeStudio/1.0", forHTTPHeaderField: "User-Agent")

        let (tempURL, response) = try await URLSession.shared.download(for: req)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw NSError(
                domain: "RimeStudio.Recipe",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "下载方案归档失败（HTTP \(http.statusCode)），请检查网络连接"]
            )
        }
        if fm.fileExists(atPath: zipPath.path) {
            try fm.removeItem(at: zipPath)
        }
        try fm.moveItem(at: tempURL, to: zipPath)

        let unzipRes = try await runProcess("/usr/bin/ditto", arguments: ["-x", "-k", zipPath.path, extractDir.path])
        guard unzipRes.exitCode == 0 else {
            throw NSError(
                domain: "RimeStudio.Recipe",
                code: Int(unzipRes.exitCode),
                userInfo: [NSLocalizedDescriptionKey: "解压方案归档失败：\(unzipRes.output)"]
            )
        }

        let children = try fm.contentsOfDirectory(
            at: extractDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        if let topDir = children.first(where: {
            ((try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false)
        }) {
            return topDir
        }
        return extractDir
    }

    /// Scans installed macOS apps for the Per-App Rules picker.
    static func scanInstalledApps() -> [InstalledMacApp] {
        let fm = FileManager.default
        let runningBundles = Set(
            NSWorkspace.shared.runningApplications
                .filter { !$0.isTerminated }
                .compactMap(\.bundleIdentifier)
        )

        let searchRoots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications/Utilities", isDirectory: true),
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        ]

        var byBundle: [String: InstalledMacApp] = [:]
        for root in searchRoots {
            guard let items = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }

            for url in items where url.pathExtension == "app" {
                guard let bundle = Bundle(url: url),
                      let bid = bundle.bundleIdentifier,
                      byBundle[bid] == nil else { continue }
                let displayName = (bundle.localizedInfoDictionary?["CFBundleDisplayName"] as? String)
                    ?? (bundle.infoDictionary?["CFBundleDisplayName"] as? String)
                    ?? (bundle.infoDictionary?["CFBundleName"] as? String)
                    ?? url.deletingPathExtension().lastPathComponent
                byBundle[bid] = InstalledMacApp(
                    bundleID: bid,
                    name: displayName,
                    path: url.path,
                    isRunning: runningBundles.contains(bid)
                )
            }
        }

        // Also include running apps (handles nested apps like Telegram.localized/Telegram.app)
        for running in NSWorkspace.shared.runningApplications where !running.isTerminated && running.activationPolicy == .regular {
            guard let bid = running.bundleIdentifier,
                  byBundle[bid] == nil,
                  let url = running.bundleURL else { continue }
            byBundle[bid] = InstalledMacApp(
                bundleID: bid,
                name: running.localizedName ?? url.deletingPathExtension().lastPathComponent,
                path: url.path,
                isRunning: true
            )
        }

        return byBundle.values.sorted { lhs, rhs in
            if lhs.isRunning != rhs.isRunning { return lhs.isRunning }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private struct ProcessResult {
        let exitCode: Int32
        let output: String
    }

    private static func runProcess(_ launchPath: String, arguments: [String]) async throws -> ProcessResult {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: launchPath)
                proc.arguments = arguments

                let pipe = Pipe()
                proc.standardOutput = pipe
                proc.standardError = pipe

                do {
                    try proc.run()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    proc.waitUntilExit()
                    let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    continuation.resume(returning: ProcessResult(exitCode: proc.terminationStatus, output: text))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
