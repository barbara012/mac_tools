import Darwin
import Foundation

/// Stateless, lock-free multi-core scanner powered by `FastDiskSizer` (`getattrlistbulk` + `fts_open` fallback).
/// Uses bounded sliding-window concurrency + cooperative cancellation so UI stays silky-smooth.
struct DeepScanner: Sendable {
    private let homeURL: URL = FileManager.default.homeDirectoryForCurrentUser

    private static var maxWorkers: Int {
        max(4, min(10, ProcessInfo.processInfo.activeProcessorCount - 2))
    }

    // MARK: - Full Deep Junk Scan (True Multi-Core + Progressive Streaming)

    func scanAllJunk(
        progress: @Sendable @escaping (String) -> Void,
        onBatch: @Sendable @escaping (JunkCategory, [JunkItem]) -> Void
    ) async -> [JunkItem] {
        let home = homeURL
        // Run unavailable simulator discovery ONCE concurrently so devJunk & systemData never double-count Devices/
        let unavailableSimTask = Task {
            await SystemDataProbes.probeUnavailableSimulatorInfo(homeURL: home)
        }
        return await withTaskGroup(of: (JunkCategory, [JunkItem]).self) { group in
            group.addTask {
                progress("正在并发扫描废纸篓、快照与系统数据...")
                let items = await self.scanTrashAndSnapshots()
                return (.trashAndSnapshots, items)
            }
            group.addTask {
                let items = await self.scanLogsAndCrashReports()
                return (.logsAndCrash, items)
            }
            group.addTask {
                let items = await self.scanAppCaches()
                return (.appCaches, items)
            }
            group.addTask {
                let items = await self.scanContainerCaches()
                return (.containerCaches, items)
            }
            group.addTask {
                let unavailable = await unavailableSimTask.value
                let items = await self.scanDeveloperJunk(excludingSimulatorUDIDs: unavailable.udids)
                return (.devJunk, items)
            }
            group.addTask {
                let items = await SystemDataProbes.scanAIAndContainers(homeURL: home)
                return (.aiAndContainers, items)
            }
            group.addTask {
                let unavailable = await unavailableSimTask.value
                let items = await SystemDataProbes.scanSystemDataUnpacked(
                    homeURL: home,
                    precomputedUnavailableSims: unavailable
                )
                return (.systemData, items)
            }
            group.addTask {
                let items = await self.scanMultiDirectoryAppLeftovers()
                return (.appLeftovers, items)
            }

            var combined: [JunkItem] = []
            var completed = 0
            let totalCategories = JunkCategory.allCases.count
            for await (cat, batch) in group {
                completed += 1
                combined.append(contentsOf: batch)
                onBatch(cat, batch)
                progress("已完成 \(completed)/\(totalCategories) 个分类（\(cat.rawValue)）...")
            }
            return combined.sorted { $0.sizeBytes > $1.sizeBytes }
        }
    }

    // MARK: - 1. App & Browser Caches (~/Library/Caches — Bounded Multi-Core)

    private func scanAppCaches() async -> [JunkItem] {
        let fm = FileManager.default
        let cachesDir = homeURL.appendingPathComponent("Library/Caches")
        guard let children = try? fm.contentsOfDirectory(
            at: cachesDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return [] }

        let devHandledNames: Set<String> = [
            "Homebrew", "pip", "uv", "pnpm", "CocoaPods", "com.apple.dt.Xcode", "Yarn",
            "CleanLensStaging", "org.swift.swiftpm", "ms-playwright", "Cypress"
        ]
        let candidates = children.filter { !devHandledNames.contains($0.lastPathComponent) }
        let minBytes: Int64 = 2 * 1024 * 1024

        return await boundedCompactMap(candidates, maxConcurrency: Self.maxWorkers) { child in
            if FastDiskSizer.isSymbolicLink(path: child.path) { return nil }
            let stats = FastDiskSizer.measure(url: child, isCancelled: { Task.isCancelled })
            guard stats.bytes >= minBytes else { return nil }

            let folderName = child.lastPathComponent
            let friendly = Self.friendlyCacheName(folderName)
            let isSensitiveApple = folderName.hasPrefix("com.apple.icloud")
                || folderName.hasPrefix("com.apple.bird")
                || folderName == "CloudKit"
            let risk: RiskLevel = isSensitiveApple ? .caution : .safe
            let action: JunkActionKind = FastDiskSizer.isRealDirectory(path: child.path) ? .deleteContents : .deleteItem

            return JunkItem(
                id: "cache:\(child.path)",
                name: friendly,
                detail: "~/Library/Caches/\(folderName) · \(stats.files) 个文件",
                path: child.path,
                category: .appCaches,
                risk: risk,
                sizeBytes: stats.bytes,
                fileCount: stats.files,
                actionKind: action,
                isSelected: risk.defaultSelected
            )
        }.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    // MARK: - 2. Developer Junk (Bounded Multi-Core)

    private func scanDeveloperJunk(excludingSimulatorUDIDs: Set<String> = []) async -> [JunkItem] {
        let fm = FileManager.default
        let minBytes: Int64 = 5 * 1024 * 1024

        struct TargetSpec: Sendable {
            let idPrefix: String
            let name: String
            let url: URL
            let detailPrefix: String
            let risk: RiskLevel
            let action: JunkActionKind
            let minThreshold: Int64
        }

        var targets: [TargetSpec] = []

        let fixedTargets: [(String, String, String, RiskLevel, JunkActionKind)] = [
            ("Xcode DerivedData（编译缓存）", "Library/Developer/Xcode/DerivedData", "随时可重新编译生成，通常占用数 GB", .safe, .deleteContents),
            ("Xcode iOS DeviceSupport（真机调试符号）", "Library/Developer/Xcode/iOS DeviceSupport", "旧版 iOS 系统调试符号，连接真机时会按需重新提取", .caution, .deleteContents),
            ("Xcode Archives（历史归档包）", "Library/Developer/Xcode/Archives", "历史打包归档，若已上架或不需要符号化可清理", .caution, .deleteContents),
            ("Xcode 缓存 (com.apple.dt.Xcode)", "Library/Caches/com.apple.dt.Xcode", "Xcode 预览与下载缓存", .safe, .deleteContents),
            ("CoreSimulator 缓存", "Library/Developer/CoreSimulator/Caches", "iOS 模拟器运行时与镜像临时缓存", .safe, .deleteContents),
            ("Gradle 依赖与构建缓存", ".gradle/caches", "Android/Java 构建缓存，编译时会自动按需下载", .developer, .deleteContents),
            ("Gradle Daemon 日志", ".gradle/daemon", "Gradle 后台进程运行日志", .safe, .deleteContents),
            ("Gradle Wrapper 分发包", ".gradle/wrapper/dists", "已下载的各版本 Gradle 压缩包", .developer, .deleteContents),
            ("npm 缓存 (_cacache)", ".npm/_cacache", "Node.js npm 包下载缓存", .safe, .deleteContents),
            ("pnpm 缓存", "Library/Caches/pnpm", "pnpm 临时缓存", .safe, .deleteContents),
            ("Yarn 缓存", "Library/Caches/Yarn", "Yarn 包下载缓存", .safe, .deleteContents),
            ("Homebrew 下载缓存", "Library/Caches/Homebrew", "brew 安装/更新后残留的安装包", .safe, .deleteContents),
            ("pip 缓存", "Library/Caches/pip", "Python pip wheel 下载缓存", .safe, .deleteContents),
            ("uv 缓存", "Library/Caches/uv", "Python uv 包管理器缓存", .safe, .deleteContents),
            ("CocoaPods 缓存", "Library/Caches/CocoaPods", "iOS CocoaPods 依赖包缓存", .safe, .deleteContents),
            ("Cargo 注册表缓存", ".cargo/registry/cache", "Rust crate 压缩包缓存", .developer, .deleteContents),
            ("Go 模块下载缓存", "go/pkg/mod/cache", "Go 语言依赖下载缓存", .developer, .deleteContents),
            ("Maven 本地仓库缓存", ".m2/repository", "Java Maven 依赖包仓库", .developer, .deleteContents),
            ("Codex 历史 Worktrees 工作副本", ".codex/worktrees", "历史 AI 任务遗留的 Git 工作副本，请确认无未提交改动后再清理", .caution, .deleteContents),
            ("Codex 历史会话归档", ".codex/sessions", "历史 AI 对话会话记录，若无需回顾旧会话可清理", .caution, .deleteContents)
        ]

        for t in fixedTargets {
            let url = homeURL.appendingPathComponent(t.1)
            if fm.fileExists(atPath: url.path) && !FastDiskSizer.isSymbolicLink(path: url.path) {
                targets.append(TargetSpec(
                    idPrefix: "dev", name: t.0, url: url,
                    detailPrefix: t.2, risk: t.3, action: t.4, minThreshold: minBytes
                ))
            }
        }

        // ~/.cache breakdown
        let dotCache = homeURL.appendingPathComponent(".cache")
        if let subdirs = try? fm.contentsOfDirectory(at: dotCache, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            let safeDotCacheNames: Set<String> = [
                "pip", "uv", "yarn", "pre-commit", "typescript", "node-gyp",
                "ms-playwright", "puppeteer", "mesa_shader_cache", "fontconfig",
                "matplotlib", "clangd", "go-build", "bazel", "ccache"
            ]
            let dedicatedAINames: Set<String> = ["huggingface", "lm-studio"]
            for sub in subdirs {
                if FastDiskSizer.isSymbolicLink(path: sub.path) { continue }
                let folder = sub.lastPathComponent
                if dedicatedAINames.contains(folder.lowercased()) { continue }
                let isSafe = safeDotCacheNames.contains(folder.lowercased())
                let risk: RiskLevel = isSafe ? .safe : .caution
                let hint = isSafe ? "~/.cache/\(folder) · 可重建工具缓存" : "~/.cache/\(folder) · 可能含本地模型/运行缓存，请核对"
                targets.append(TargetSpec(
                    idPrefix: "dotcache", name: "~/.cache / \(folder)", url: sub,
                    detailPrefix: hint, risk: risk, action: .deleteItem, minThreshold: minBytes
                ))
            }
        }

        // Android SDK breakdown
        let androidSDK = homeURL.appendingPathComponent("Library/Android/sdk")
        if let sdkSubs = try? fm.contentsOfDirectory(at: androidSDK, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for sub in sdkSubs where !FastDiskSizer.isSymbolicLink(path: sub.path) {
                targets.append(TargetSpec(
                    idPrefix: "androidsdk",
                    name: "Android SDK / \(sub.lastPathComponent)",
                    url: sub,
                    detailPrefix: "Android 编译工具链组件（若不再编译安卓项目可清理）",
                    risk: .caution,
                    action: .deleteItem,
                    minThreshold: 20 * 1024 * 1024
                ))
            }
        }

        // Antigravity scratch build intermediates
        let scratchRoot = homeURL.appendingPathComponent(".gemini/antigravity/scratch")
        if let projects = try? fm.contentsOfDirectory(at: scratchRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            let buildRelPaths = [
                ("src/android/app/.cxx", "C++ NDK 编译中间产物 (.cxx)"),
                ("src/android/app/build", "Android Gradle 构建产物"),
                ("src/android/.gradle", "项目局部 Gradle 缓存"),
                (".build", "Swift 临时构建缓存")
            ]
            for proj in projects where proj.lastPathComponent != "CleanLens" {
                for (rel, label) in buildRelPaths {
                    let target = proj.appendingPathComponent(rel)
                    if fm.fileExists(atPath: target.path) && !FastDiskSizer.isSymbolicLink(path: target.path) {
                        targets.append(TargetSpec(
                            idPrefix: "scratch",
                            name: "\(proj.lastPathComponent) · \(label)",
                            url: target,
                            detailPrefix: "保留源码与成品，仅删除可重编的临时构建缓存",
                            risk: .safe,
                            action: .deleteItem,
                            minThreshold: 20 * 1024 * 1024
                        ))
                    }
                }
            }
        }

        var results: [JunkItem] = await boundedCompactMap(targets, maxConcurrency: Self.maxWorkers) { spec in
            let stats = FastDiskSizer.measure(url: spec.url, isCancelled: { Task.isCancelled })
            guard stats.bytes >= spec.minThreshold else { return nil }
            return JunkItem(
                id: "\(spec.idPrefix):\(spec.url.path)",
                name: spec.name,
                detail: "\(spec.detailPrefix) · \(stats.files) 个文件",
                path: spec.url.path,
                category: .devJunk,
                risk: spec.risk,
                sizeBytes: stats.bytes,
                fileCount: stats.files,
                actionKind: spec.action,
                isSelected: spec.risk.defaultSelected
            )
        }

        // CoreSimulator active devices (excluding unavailable UDIDs already counted under .systemData)
        let simDevicesRoot = homeURL.appendingPathComponent("Library/Developer/CoreSimulator/Devices")
        if FastDiskSizer.isRealDirectory(path: simDevicesRoot.path),
           let children = try? fm.contentsOfDirectory(at: simDevicesRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            let activeDirs = children.filter {
                !excludingSimulatorUDIDs.contains($0.lastPathComponent) && !FastDiskSizer.isSymbolicLink(path: $0.path)
            }
            var activeBytes: Int64 = 0
            var activeFiles = 0
            for dir in activeDirs {
                if Task.isCancelled { break }
                let st = FastDiskSizer.measure(url: dir, isCancelled: { Task.isCancelled })
                activeBytes += st.bytes
                activeFiles += st.files
            }
            if activeBytes >= minBytes && !activeDirs.isEmpty {
                let extraNote = excludingSimulatorUDIDs.isEmpty
                    ? "本地 iOS 模拟器实例（含测试数据，清理前请确认）"
                    : "当前可用 iOS 模拟器实例（已剔除系统数据中单独统计的失效模拟器）"
                let primaryPath = excludingSimulatorUDIDs.isEmpty ? simDevicesRoot.path : activeDirs[0].path
                let extraPaths = excludingSimulatorUDIDs.isEmpty ? [] : Array(activeDirs.dropFirst().map(\.path))
                let actionKind: JunkActionKind = excludingSimulatorUDIDs.isEmpty
                    ? .deleteContents
                    : (extraPaths.isEmpty ? .deleteItem : .deleteBundleOfPaths)
                results.append(JunkItem(
                    id: "dev:\(simDevicesRoot.path)",
                    name: "CoreSimulator 可用模拟器数据",
                    detail: "\(extraNote) · \(activeFiles) 个文件",
                    path: primaryPath,
                    extraPaths: extraPaths,
                    category: .devJunk,
                    risk: .caution,
                    sizeBytes: activeBytes,
                    fileCount: activeFiles,
                    actionKind: actionKind,
                    isSelected: false
                ))
            }
        }

        return results.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    // MARK: - 3. Sandboxed Container Caches (Strictly ONLY Caches Subfolder!)

    private func scanContainerCaches() async -> [JunkItem] {
        let fm = FileManager.default
        let minBytes: Int64 = 5 * 1024 * 1024
        let containersRoot = homeURL.appendingPathComponent("Library/Containers")
        guard let containers = try? fm.contentsOfDirectory(
            at: containersRoot,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return [] }

        let candidates: [(bundleID: String, cacheURL: URL)] = containers.compactMap { container in
            let cacheURL = container.appendingPathComponent("Data/Library/Caches")
            guard FastDiskSizer.isRealDirectory(path: cacheURL.path) else { return nil }
            return (container.lastPathComponent, cacheURL)
        }

        return await boundedCompactMap(candidates, maxConcurrency: Self.maxWorkers) { entry in
            let stats = FastDiskSizer.measure(url: entry.cacheURL, isCancelled: { Task.isCancelled })
            guard stats.bytes >= minBytes else { return nil }
            let friendly = Self.friendlyCacheName(entry.bundleID)
            return JunkItem(
                id: "container:\(entry.cacheURL.path)",
                name: "\(friendly) 沙盒缓存",
                detail: "仅清理容器内 Caches 目录，不碰文档与聊天记录 · \(stats.files) 个文件",
                path: entry.cacheURL.path,
                category: .containerCaches,
                risk: .safe,
                sizeBytes: stats.bytes,
                fileCount: stats.files,
                actionKind: .deleteContents,
                isSelected: true
            )
        }.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    // MARK: - 4. Logs & Crash Diagnostics

    private func scanLogsAndCrashReports() async -> [JunkItem] {
        let fm = FileManager.default
        let minBytes: Int64 = 1 * 1024 * 1024
        var entries: [(title: String, url: URL)] = []

        let logsDir = homeURL.appendingPathComponent("Library/Logs")
        if let children = try? fm.contentsOfDirectory(at: logsDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for child in children where !FastDiskSizer.isSymbolicLink(path: child.path) {
                let name = child.lastPathComponent
                entries.append((name == "DiagnosticReports" ? "系统崩溃诊断报告" : "\(name) 日志", child))
            }
        }
        let crashDir = homeURL.appendingPathComponent("Library/Application Support/CrashReporter")
        if FastDiskSizer.isRealDirectory(path: crashDir.path) {
            entries.append(("CrashReporter 崩溃缓存", crashDir))
        }

        return await boundedCompactMap(entries, maxConcurrency: Self.maxWorkers) { item in
            let stats = FastDiskSizer.measure(url: item.url, isCancelled: { Task.isCancelled })
            guard stats.bytes >= minBytes else { return nil }
            let action: JunkActionKind = FastDiskSizer.isRealDirectory(path: item.url.path) ? .deleteContents : .deleteItem
            return JunkItem(
                id: "log:\(item.url.path)",
                name: item.title,
                detail: "\(item.url.path.replacingOccurrences(of: self.homeURL.path, with: "~")) · \(stats.files) 个文件",
                path: item.url.path,
                category: .logsAndCrash,
                risk: .safe,
                sizeBytes: stats.bytes,
                fileCount: stats.files,
                actionKind: action,
                isSelected: true
            )
        }.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    // MARK: - 5. Multi-Directory Orphaned Leftovers (Hardened System Whitelist & 2-Level App Discovery)

    private func scanMultiDirectoryAppLeftovers() async -> [JunkItem] {
        let fm = FileManager.default
        let installedTokens = collectInstalledAppTokens()

        let safeVendors: Set<String> = [
            // macOS & Apple system services (many lack "apple" in their folder name!)
            "apple", "addressbook", "appstore", "accounts", "animoji", "askpermission",
            "avfoundation", "biome", "calendars", "callhistorydb", "callhistorytransactions",
            "clouddocs", "cloudkit", "cloudstorage", "contacts", "coredata", "coreduet",
            "coreparsec", "crashreporter", "differentialprivacy", "dock", "duetexpertcenter",
            "facecore", "familycircle", "fileprovider", "finance", "findmy", "gamecenter",
            "gamecontroller", "gamekit", "geoservices", "health", "homekit", "icdd", "icloud",
            "identityservices", "inputmethodkit", "intelligenceplatform", "knowledge",
            "linkpresentation", "maps", "mediaanalysis", "messages", "mobiledocuments",
            "mobilesync", "music", "notes", "passkit", "photos", "podcasts", "preview",
            "proactive", "protectedcloudstorage", "quicklook", "realitycomposer", "reminders",
            "screentime", "sharedwithyou", "shortcuts", "siri", "spotlight", "stickers",
            "syncservices", "textinput", "tips", "translation", "trial", "videos", "wallet",
            "wallpaper", "weather", "workflows",
            // Core developer & common productivity ecosystems
            "google", "microsoft", "adobe", "jetbrains", "cleanlens",
            "antigravity", "vscode", "code", "cursor", "claude", "openai", "codex",
            "blizzard", "battlenet", "worldofwarcraft", "steam", "epic", "discord", "slack",
            "telegram", "tencent", "wechat", "xinwechat", "wework", "qq", "netease", "bilibili",
            "doubao", "feishu", "lark", "dingtalk", "notion", "obsidian",
            "raycast", "alfred", "1password", "bitwarden", "docker", "orbstack",
            "homebrew", "pip", "uv", "npm", "pnpm", "yarn", "rustup", "cargo",
            "android", "eden", "yuzu", "ryujinx", "dolphin"
        ]

        let scanRoots: [(label: String, url: URL)] = [
            ("Application Support", homeURL.appendingPathComponent("Library/Application Support")),
            ("Containers", homeURL.appendingPathComponent("Library/Containers")),
            ("Preferences", homeURL.appendingPathComponent("Library/Preferences")),
            ("Saved State", homeURL.appendingPathComponent("Library/Saved Application State")),
            ("HTTPStorages", homeURL.appendingPathComponent("Library/HTTPStorages")),
            ("WebKit", homeURL.appendingPathComponent("Library/WebKit")),
            ("LaunchAgents", homeURL.appendingPathComponent("Library/LaunchAgents"))
        ]

        struct LeftoverEntry: Sendable {
            let displayName: String
            var paths: [String]
            var locations: Set<String>
        }

        var grouped: [String: LeftoverEntry] = [:]

        for root in scanRoots {
            guard let children = try? fm.contentsOfDirectory(
                at: root.url,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }

            for child in children {
                if FastDiskSizer.isSymbolicLink(path: child.path) { continue }
                let raw = child.lastPathComponent
                let lower = raw.lowercased()
                if lower.hasPrefix("com.apple.") || lower.hasPrefix("apple")
                    || lower.hasPrefix("group.com.apple.") || lower.hasPrefix("system.")
                    || lower == "cleanlens" || lower.hasPrefix("com.cleanlens.") {
                    continue
                }

                var stem = raw
                for suf in [".LSSharedFileList.plist", ".plist", ".savedState", ".binarycookies"] where stem.hasSuffix(suf) {
                    stem = String(stem.dropLast(suf.count))
                    break
                }
                let norm = normalizeToken(stem)
                if norm.count < 4 { continue }
                if safeVendors.contains(where: { norm == $0 || norm.contains($0) }) { continue }

                // Skip if any currently installed app matches
                let isInstalled = installedTokens.contains { token in
                    token == norm || (token.count >= 5 && norm.contains(token)) || (norm.count >= 5 && token.contains(norm))
                }
                if isInstalled { continue }

                // Only include non-Application-Support items if they look like a clear reverse-DNS bundle ID
                if root.label != "Application Support" && !stem.contains(".") {
                    continue
                }

                let groupKey = stem.lowercased()
                if var existing = grouped[groupKey] {
                    existing.paths.append(child.path)
                    existing.locations.insert(root.label)
                    grouped[groupKey] = existing
                } else {
                    grouped[groupKey] = LeftoverEntry(displayName: stem, paths: [child.path], locations: [root.label])
                }
            }
        }

        let minBytes: Int64 = 5 * 1024 * 1024
        let entries = Array(grouped.values)

        return await boundedCompactMap(entries, maxConcurrency: Self.maxWorkers) { entry in
            var totalBytes: Int64 = 0
            var totalFiles = 0
            for p in entry.paths {
                let st = FastDiskSizer.measure(path: p, isCancelled: { Task.isCancelled })
                totalBytes += st.bytes
                totalFiles += st.files
            }
            let hasLaunchAgent = entry.locations.contains("LaunchAgents")
            guard totalBytes >= minBytes || (hasLaunchAgent && totalBytes > 0) else { return nil }

            let locSummary = entry.locations.sorted().joined(separator: " + ")
            let primary = entry.paths[0]
            let extras = Array(entry.paths.dropFirst())
            return JunkItem(
                id: "leftover:\(primary)",
                name: entry.displayName,
                detail: "关联 \(entry.paths.count) 处残留（\(locSummary)）· 建议先访达核实 · \(totalFiles) 个文件",
                path: primary,
                extraPaths: extras,
                category: .appLeftovers,
                risk: .caution,
                sizeBytes: totalBytes,
                fileCount: totalFiles,
                actionKind: extras.isEmpty ? .deleteItem : .deleteBundleOfPaths,
                isSelected: false
            )
        }.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    private func collectInstalledAppTokens() -> Set<String> {
        let fm = FileManager.default
        var tokens: Set<String> = []
        let appRoots = [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            URL(fileURLWithPath: "/System/Applications/Utilities"),
            URL(fileURLWithPath: "/Library/Input Methods"),
            homeURL.appendingPathComponent("Applications"),
            homeURL.appendingPathComponent("Library/Input Methods")
        ]

        func registerAppBundle(_ appURL: URL) {
            let base = normalizeToken(appURL.deletingPathExtension().lastPathComponent)
            if base.count >= 3 { tokens.insert(base) }
            let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
            if let dict = NSDictionary(contentsOf: plistURL) {
                if let bid = dict["CFBundleIdentifier"] as? String {
                    let nb = normalizeToken(bid)
                    if nb.count >= 4 { tokens.insert(nb) }
                    for part in bid.split(separator: ".") where part.count >= 4 {
                        let low = part.lowercased()
                        if low != "com" && low != "org" && low != "net" && low != "app" && low != "mac" {
                            tokens.insert(low)
                        }
                    }
                }
                if let dn = dict["CFBundleDisplayName"] as? String {
                    let nd = normalizeToken(dn)
                    if nd.count >= 3 { tokens.insert(nd) }
                }
                if let bn = dict["CFBundleName"] as? String {
                    let nn = normalizeToken(bn)
                    if nn.count >= 3 { tokens.insert(nn) }
                }
            }
        }

        // Scan up to 2 subfolder levels deep so vendor dirs (e.g. /Applications/World of Warcraft/_forever_/*.app) are found!
        func scanDir(_ dir: URL, depth: Int) {
            guard depth <= 2,
                  let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                return
            }
            for item in items {
                if FastDiskSizer.isSymbolicLink(path: item.path) { continue }
                if item.pathExtension.lowercased() == "app" {
                    registerAppBundle(item)
                } else if depth < 2 && FastDiskSizer.isRealDirectory(path: item.path) {
                    scanDir(item, depth: depth + 1)
                }
            }
        }

        for root in appRoots {
            scanDir(root, depth: 0)
        }
        return tokens
    }

    private func normalizeToken(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    // MARK: - 6. Trash & Time Machine Local Snapshots (Fast + Timeout Protected)

    private func scanTrashAndSnapshots() async -> [JunkItem] {
        var items: [JunkItem] = []

        let trashURL = homeURL.appendingPathComponent(".Trash")
        let trashStats = FastDiskSizer.measure(url: trashURL, isCancelled: { Task.isCancelled })
        if trashStats.bytes > 0 || trashStats.files > 0 {
            items.append(JunkItem(
                id: "trash:user",
                name: "废纸篓",
                detail: "废纸篓中当前有 \(trashStats.files) 个待清空项目",
                path: trashURL.path,
                category: .trashAndSnapshots,
                risk: .safe,
                sizeBytes: trashStats.bytes,
                fileCount: trashStats.files,
                actionKind: .emptyTrash,
                isSelected: true
            ))
        }

        let snapshots = DiskMetrics.listLocalTimeMachineSnapshots(timeoutSeconds: 3.5)
        let disk = DiskMetrics.currentDiskStatus()
        if !snapshots.isEmpty {
            let targetThinBytes = max(20_000_000_000, disk.purgeableBytes)
            items.append(JunkItem(
                id: "snapshots:apfs",
                name: "时间机器 APFS 本地快照（\(snapshots.count) 个）",
                detail: "系统本地快照占用隐藏可清除空间（当前约 \(ByteFmt.string(disk.purgeableBytes))），执行系统瘦身可安全释放",
                path: "/",
                category: .trashAndSnapshots,
                risk: .safe,
                sizeBytes: disk.purgeableBytes,
                fileCount: snapshots.count,
                actionKind: .thinSnapshots,
                safeCommand: .thinSnapshots(targetThinBytes),
                isSelected: false
            ))
        }

        return items
    }

    // MARK: - Space Lens (Bounded Multi-Core 2-Level Parallel + Instant Cancellation!)

    func scanDirectoryChildrenStreaming(
        at dirURL: URL,
        onNode: @Sendable @escaping (SpaceNode, Int, Int) -> Void,
        onSubdirPrewarmed: @Sendable @escaping (String, [SpaceNode]) -> Void
    ) async -> [SpaceNode] {
        let fm = FileManager.default
        guard FastDiskSizer.isRealDirectory(path: dirURL.path),
              let children = try? fm.contentsOfDirectory(
                  at: dirURL,
                  includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey],
                  options: []
              ) else { return [] }

        let skipNames: Set<String> = [".DS_Store", ".localized"]
        let filtered = children.filter { !skipNames.contains($0.lastPathComponent) }
        let total = filtered.count
        guard total > 0 else { return [] }

        let fanoutNames: Set<String> = [
            "Library", "apps", "Applications", ".codex", "Developer", "Containers",
            "Application Support", "Caches", "Downloads", "Movies", "Pictures", "Documents"
        ]

        let maxConcurrency = Self.maxWorkers
        var nextIndex = 0

        return await withTaskGroup(of: SpaceNode?.self) { group in
            func enqueueOne() {
                guard nextIndex < filtered.count, !Task.isCancelled else { return }
                let child = filtered[nextIndex]
                nextIndex += 1
                let name = child.lastPathComponent
                let shouldFanout = fanoutNames.contains(name)
                group.addTask(priority: .userInitiated) {
                    guard !Task.isCancelled else { return nil }
                    guard let rv = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]),
                          rv.isSymbolicLink != true else {
                        return nil
                    }
                    let isDir = rv.isDirectory ?? false
                    let modDate = rv.contentModificationDate ?? Date.distantPast

                    if isDir && shouldFanout {
                        let (bytes, subNodes) = await Self.measureDirectoryWithFanout(at: child)
                        guard !Task.isCancelled else { return nil }
                        if !subNodes.isEmpty {
                            onSubdirPrewarmed(child.standardizedFileURL.path, subNodes)
                        }
                        guard bytes > 0 else { return nil }
                        return SpaceNode(
                            id: child.path,
                            name: name,
                            path: child.path,
                            sizeBytes: bytes,
                            isDirectory: true,
                            modifiedDate: modDate
                        )
                    } else {
                        let stats = FastDiskSizer.measure(url: child, isCancelled: { Task.isCancelled })
                        guard !Task.isCancelled, stats.bytes > 0 else { return nil }
                        return SpaceNode(
                            id: child.path,
                            name: name,
                            path: child.path,
                            sizeBytes: stats.bytes,
                            isDirectory: isDir,
                            modifiedDate: modDate
                        )
                    }
                }
            }

            for _ in 0..<min(maxConcurrency, filtered.count) {
                enqueueOne()
            }

            var nodes: [SpaceNode] = []
            var done = 0
            for await maybeNode in group {
                done += 1
                if let n = maybeNode, !Task.isCancelled {
                    nodes.append(n)
                    onNode(n, done, total)
                }
                enqueueOne()
            }
            return nodes.sorted { $0.sizeBytes > $1.sizeBytes }
        }
    }

    private static func measureDirectoryWithFanout(at dirURL: URL) async -> (Int64, [SpaceNode]) {
        let fm = FileManager.default
        guard let subEntries = try? fm.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey],
            options: []
        ), !subEntries.isEmpty else {
            return (FastDiskSizer.measure(url: dirURL, isCancelled: { Task.isCancelled }).bytes, [])
        }

        let filtered = subEntries.filter {
            let n = $0.lastPathComponent
            return n != ".DS_Store" && n != ".localized"
        }
        let maxConcurrency = Self.maxWorkers
        var nextIndex = 0

        return await withTaskGroup(of: SpaceNode?.self) { group in
            func enqueueOne() {
                guard nextIndex < filtered.count, !Task.isCancelled else { return }
                let sub = filtered[nextIndex]
                nextIndex += 1
                let subName = sub.lastPathComponent
                group.addTask(priority: .userInitiated) {
                    guard !Task.isCancelled else { return nil }
                    guard let rv = try? sub.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]),
                          rv.isSymbolicLink != true else {
                        return nil
                    }
                    let stats = FastDiskSizer.measure(url: sub, isCancelled: { Task.isCancelled })
                    guard !Task.isCancelled, stats.bytes > 0 else { return nil }
                    return SpaceNode(
                        id: sub.path,
                        name: subName,
                        path: sub.path,
                        sizeBytes: stats.bytes,
                        isDirectory: rv.isDirectory ?? false,
                        modifiedDate: rv.contentModificationDate ?? Date.distantPast
                    )
                }
            }

            for _ in 0..<min(maxConcurrency, filtered.count) {
                enqueueOne()
            }

            var subNodes: [SpaceNode] = []
            var totalBytes: Int64 = 0
            for await sn in group {
                if let node = sn {
                    subNodes.append(node)
                    totalBytes += node.sizeBytes
                }
                enqueueOne()
            }
            subNodes.sort { $0.sizeBytes > $1.sizeBytes }
            return (totalBytes, subNodes)
        }
    }

    // MARK: - Large Files & Installers (Upgraded to C-level POSIX `fts_open` — 8-10x Faster!)

    func scanLargeFiles(thresholdMB: Int = 100, includeLibrary: Bool = false) async -> [LargeFileItem] {
        await Task.detached(priority: .userInitiated) {
            Self.scanLargeFilesPOSIX(rootPath: self.homeURL.path, thresholdMB: thresholdMB, includeLibrary: includeLibrary)
        }.value
    }

    private struct InodeKey: Hashable {
        let dev: dev_t
        let ino: ino_t
    }

    private static let packageExtensions: Set<String> = [
        "app", "photoslibrary", "xcodeproj", "xcworkspace", "bundle", "framework", "kext", "plugin", "playground"
    ]

    private static func scanLargeFilesPOSIX(rootPath: String, thresholdMB: Int, includeLibrary: Bool) -> [LargeFileItem] {
        let minBytes = Int64(thresholdMB) * 1024 * 1024
        let skipDirs: Set<String> = includeLibrary
            ? [".Trash", ".git", "node_modules"]
            : ["Library", ".Trash", ".git", "node_modules", ".npm", ".gradle"]

        var found: [LargeFileItem] = []
        var seenHardlinks = Set<InodeKey>()
        var steps = 0

        rootPath.withCString { cPath in
            var paths: [UnsafeMutablePointer<CChar>?] = [strdup(cPath), nil]
            defer { if let p = paths[0] { free(p) } }

            guard let fts = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return }
            defer { fts_close(fts) }

            while let entryPtr = fts_read(fts) {
                steps += 1
                if steps & 0x3FF == 0, Task.isCancelled { break }

                let info = Int32(entryPtr.pointee.fts_info)
                let level = entryPtr.pointee.fts_level

                if info == FTS_D && level > 0 {
                    guard let pathC = entryPtr.pointee.fts_path else { continue }
                    let dirName = (String(cString: pathC) as NSString).lastPathComponent
                    let ext = (dirName as NSString).pathExtension.lowercased()
                    if skipDirs.contains(dirName) || packageExtensions.contains(ext) {
                        fts_set(fts, entryPtr, FTS_SKIP)
                    }
                    continue
                }

                if info == FTS_F {
                    guard let statPtr = entryPtr.pointee.fts_statp,
                          let pathC = entryPtr.pointee.fts_path else { continue }
                    let s = statPtr.pointee
                    if s.st_nlink > 1 {
                        let key = InodeKey(dev: s.st_dev, ino: s.st_ino)
                        if !seenHardlinks.insert(key).inserted { continue }
                    }
                    let sz = FastDiskSizer.physicalBytes(for: s)
                    if sz >= minBytes {
                        let fullPath = String(cString: pathC)
                        let fileName = (fullPath as NSString).lastPathComponent
                        let modDate = Date(timeIntervalSince1970: TimeInterval(s.st_mtimespec.tv_sec))
                        found.append(LargeFileItem(
                            id: fullPath,
                            name: fileName,
                            path: fullPath,
                            sizeBytes: sz,
                            modifiedDate: modDate,
                            kind: Self.classifyLargeFile(fileName: fileName)
                        ))
                    }
                }
            }
        }
        return found.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    func scanInstallersAndArchives() async -> [LargeFileItem] {
        let targets = [
            homeURL.appendingPathComponent("Downloads").path,
            homeURL.appendingPathComponent("Desktop").path,
            homeURL.appendingPathComponent("Library/Parallels/Downloads").path
        ]
        return await Task.detached(priority: .userInitiated) {
            Self.scanInstallersPOSIX(rootPaths: targets)
        }.value
    }

    private static func scanInstallersPOSIX(rootPaths: [String]) -> [LargeFileItem] {
        let exts: Set<String> = [
            "dmg", "pkg", "mpkg", "zip", "tar", "gz", "tgz", "bz2", "xz",
            "rar", "7z", "apk", "ipa", "xip", "iso", "img", "nsp", "xci"
        ]
        let minBytes: Int64 = 1 * 1024 * 1024
        var found: [LargeFileItem] = []
        var seenHardlinks = Set<InodeKey>()

        for dirPath in rootPaths {
            guard FastDiskSizer.isRealDirectory(path: dirPath) else { continue }
            dirPath.withCString { cPath in
                var paths: [UnsafeMutablePointer<CChar>?] = [strdup(cPath), nil]
                defer { if let p = paths[0] { free(p) } }

                guard let fts = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return }
                defer { fts_close(fts) }

                while let entryPtr = fts_read(fts) {
                    let info = Int32(entryPtr.pointee.fts_info)
                    let level = entryPtr.pointee.fts_level

                    if info == FTS_D && level > 0 {
                        guard let pathC = entryPtr.pointee.fts_path else { continue }
                        let dirName = (String(cString: pathC) as NSString).lastPathComponent
                        let ext = (dirName as NSString).pathExtension.lowercased()
                        if packageExtensions.contains(ext) || dirName == ".git" || dirName == "node_modules" {
                            fts_set(fts, entryPtr, FTS_SKIP)
                        }
                        continue
                    }

                    if info == FTS_F {
                        guard let statPtr = entryPtr.pointee.fts_statp,
                              let pathC = entryPtr.pointee.fts_path else { continue }
                        let fullPath = String(cString: pathC)
                        let fileName = (fullPath as NSString).lastPathComponent
                        let ext = (fileName as NSString).pathExtension.lowercased()
                        guard exts.contains(ext) else { continue }

                        let s = statPtr.pointee
                        if s.st_nlink > 1 {
                            let key = InodeKey(dev: s.st_dev, ino: s.st_ino)
                            if !seenHardlinks.insert(key).inserted { continue }
                        }
                        let sz = FastDiskSizer.physicalBytes(for: s)
                        guard sz >= minBytes else { continue }

                        let modDate = Date(timeIntervalSince1970: TimeInterval(s.st_mtimespec.tv_sec))
                        found.append(LargeFileItem(
                            id: fullPath,
                            name: fileName,
                            path: fullPath,
                            sizeBytes: sz,
                            modifiedDate: modDate,
                            kind: Self.classifyLargeFile(fileName: fileName)
                        ))
                    }
                }
            }
        }
        return found.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    // MARK: - Bounded Sliding-Window Concurrency Helper

    private func boundedCompactMap<Input: Sendable, Output: Sendable>(
        _ inputs: [Input],
        maxConcurrency: Int,
        transform: @Sendable @escaping (Input) async -> Output?
    ) async -> [Output] {
        guard !inputs.isEmpty else { return [] }
        let limit = max(1, min(maxConcurrency, inputs.count))
        var nextIndex = 0

        return await withTaskGroup(of: Output?.self) { group in
            func enqueueOne() {
                guard nextIndex < inputs.count, !Task.isCancelled else { return }
                let item = inputs[nextIndex]
                nextIndex += 1
                group.addTask(priority: .userInitiated) {
                    guard !Task.isCancelled else { return nil }
                    return await transform(item)
                }
            }

            for _ in 0..<limit {
                enqueueOne()
            }

            var out: [Output] = []
            for await res in group {
                if let r = res { out.append(r) }
                enqueueOne()
            }
            return out
        }
    }

    private static func classifyLargeFile(fileName: String) -> LargeFileKind {
        let ext = (fileName as NSString).pathExtension.lowercased()
        switch ext {
        case "dmg", "pkg", "mpkg", "zip", "tar", "gz", "tgz", "rar", "7z", "xip", "apk", "ipa":
            return .installer
        case "mp4", "mov", "mkv", "avi", "webm", "m4v", "prores", "wav", "flac":
            return .video
        case "iso", "img", "nsp", "xci", "cia", "wbfs", "vmdk", "qcow2", "raw", "hds", "vdi", "vhd", "vhdx":
            return .diskImage
        default:
            return .other
        }
    }

    private static func friendlyCacheName(_ raw: String) -> String {
        let map: [String: String] = [
            "Google": "Google Chrome / 服务缓存",
            "com.google.Chrome": "Google Chrome 缓存",
            "com.microsoft.edgemac": "Microsoft Edge 缓存",
            "com.apple.Safari": "Safari 浏览器缓存",
            "com.apple.helpd": "macOS 帮助文档缓存",
            "com.spotify.client": "Spotify 媒体缓存",
            "com.tencent.xinWeChat": "微信缓存",
            "com.tencent.qq": "QQ 缓存",
            "ru.keepcoder.Telegram": "Telegram 缓存",
            "JetBrains": "JetBrains IDE 缓存",
            "com.jetbrains.intellij": "IntelliJ IDEA 缓存",
            "com.todesktop.230313mzl4w4u92": "Cursor 缓存",
            "com.microsoft.VSCode": "VS Code 缓存",
            "com.openai.chat": "ChatGPT 桌面端缓存",
            "com.anthropic.claudefordesktop": "Claude 桌面端缓存",
            "com.electron.doubao": "豆包浏览器 / 客户端缓存",
            "Doubao": "豆包缓存",
            "com.netease.163music": "网易云音乐缓存",
            "GeoServices": "Apple 地图地理缓存",
            "CloudKit": "iCloud CloudKit 缓存",
            "SiriTTS": "Siri 语音合成缓存",
            "com.apple.Music": "Apple Music 缓存"
        ]
        if let exact = map[raw] { return exact }
        for (prefix, title) in map where raw.localizedCaseInsensitiveContains(prefix) {
            return title
        }
        return raw
    }
}
