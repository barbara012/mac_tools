import Darwin
import Foundation

/// Deep probes that unpack macOS "System Data" bloat across local AI model stores, container engines,
/// Xcode/Simulator artifacts, temporary system directories, and read-only heavy hitters (iOS backups, VMs, swap).
enum SystemDataProbes {
    struct OllamaModelInfo: Sendable, Equatable {
        let modelName: String
        let totalBytes: Int64
        let uniqueBytes: Int64
        let manifestPath: String
        let layerCount: Int
    }

    struct UnavailableSimulatorsInfo: Sendable, Equatable {
        let udids: Set<String>
        let totalBytes: Int64
    }

    /// Deducts Docker CLI reclaimable cache/image bytes from Docker.raw report-only size so physical disk usage is never double-counted.
    static func dockerRawRemainingBytes(rawDiskBytes: Int64, reclaimableBytes: Int64) -> Int64 {
        max(0, rawDiskBytes - max(0, reclaimableBytes))
    }

    static func scanAIAndContainers(homeURL: URL) async -> [JunkItem] {
        var items: [JunkItem] = []

        // 1a. Ollama per-model inspection via manifests (respects shared blob layers!)
        let ollamaModelsRoot = homeURL.appendingPathComponent(".ollama/models")
        let ollamaModels = parseOllamaModels(modelsRoot: ollamaModelsRoot)
        for model in ollamaModels where model.totalBytes >= 10 * 1024 * 1024 {
            let sharedNote = model.uniqueBytes < model.totalBytes
                ? "总计 \(ByteFmt.string(model.totalBytes))，独占可立刻释放 \(ByteFmt.string(model.uniqueBytes))"
                : "独立占用 \(ByteFmt.string(model.totalBytes))"
            items.append(JunkItem(
                id: "ollama:\(model.modelName)",
                name: "Ollama · \(model.modelName)",
                detail: "\(sharedNote) · 通过 `ollama rm` 安全移除，不破坏共享层",
                path: model.manifestPath,
                category: .aiAndContainers,
                risk: .caution,
                sizeBytes: model.uniqueBytes > 0 ? model.uniqueBytes : model.totalBytes,
                fileCount: model.layerCount,
                actionKind: .runSafeCommand,
                safeCommand: .ollamaRemoveModel(model.modelName),
                isSelected: false
            ))
        }

        // 1b. Hugging Face Hub per-model / dataset breakdown
        let hfHub = homeURL.appendingPathComponent(".cache/huggingface/hub")
        if FastDiskSizer.isRealDirectory(path: hfHub.path),
           let entries = try? FileManager.default.contentsOfDirectory(
               at: hfHub,
               includingPropertiesForKeys: nil,
               options: [.skipsHiddenFiles]
           ) {
            for entry in entries where !FastDiskSizer.isSymbolicLink(path: entry.path) {
                let raw = entry.lastPathComponent
                guard raw.hasPrefix("models--") || raw.hasPrefix("datasets--") else { continue }
                let stats = FastDiskSizer.measure(url: entry, isCancelled: { Task.isCancelled })
                guard stats.bytes >= 20 * 1024 * 1024 else { continue }
                let pretty = formatHuggingFaceFolder(raw)
                items.append(JunkItem(
                    id: "hf:\(entry.path)",
                    name: "Hugging Face · \(pretty)",
                    detail: "~/.cache/huggingface/hub/\(raw) · \(stats.files) 个文件",
                    path: entry.path,
                    category: .aiAndContainers,
                    risk: .caution,
                    sizeBytes: stats.bytes,
                    fileCount: stats.files,
                    actionKind: .deleteItem,
                    isSelected: false
                ))
            }
        }

        // 1c. LM Studio models
        let lmRoots = [
            homeURL.appendingPathComponent(".cache/lm-studio/models"),
            homeURL.appendingPathComponent(".lmstudio/models")
        ]
        for lmRoot in lmRoots where FastDiskSizer.isRealDirectory(path: lmRoot.path) {
            if let publishers = try? FileManager.default.contentsOfDirectory(
                at: lmRoot,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) {
                for pub in publishers where FastDiskSizer.isRealDirectory(path: pub.path) {
                    let stats = FastDiskSizer.measure(url: pub, isCancelled: { Task.isCancelled })
                    guard stats.bytes >= 50 * 1024 * 1024 else { continue }
                    items.append(JunkItem(
                        id: "lmstudio:\(pub.path)",
                        name: "LM Studio · \(pub.lastPathComponent)",
                        detail: "本地大模型权重目录 · \(stats.files) 个文件",
                        path: pub.path,
                        category: .aiAndContainers,
                        risk: .caution,
                        sizeBytes: stats.bytes,
                        fileCount: stats.files,
                        actionKind: .deleteItem,
                        isSelected: false
                    ))
                }
            }
        }

        // 1d. Docker CLI reclaimable build cache & dangling images (non-blocking async probe, strictly safe targets only!)
        let dockerReclaimableItems = await probeDockerReclaimable()
        items.append(contentsOf: dockerReclaimableItems)
        let dockerReclaimableBytes = dockerReclaimableItems.reduce(Int64(0)) { $0 + $1.sizeBytes }

        // 1e. Docker Desktop / OrbStack virtual disk images (read-only transparency!)
        let containerDisks: [(title: String, rel: String, desc: String, isDockerRaw: Bool)] = [
            ("Docker Desktop 虚拟磁盘 (Docker.raw)", "Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw", "Docker 镜像与卷的实际磁盘镜像，仅透视展示；请在 Docker 内清理", true),
            ("OrbStack 容器与虚拟磁盘", "Library/Group Containers/HUAQ24HBR6.dev.orbstack/data", "OrbStack 容器/Linux 虚拟机实际存储，仅透视展示", false),
            ("Colima 虚拟机数据", ".colima", "Colima 轻量容器虚拟机磁盘，仅透视展示", false)
        ]
        for disk in containerDisks {
            let url = homeURL.appendingPathComponent(disk.rel)
            if FileManager.default.fileExists(atPath: url.path) && !FastDiskSizer.isSymbolicLink(path: url.path) {
                let stats = FastDiskSizer.measure(url: url, isCancelled: { Task.isCancelled })
                guard stats.bytes >= 100 * 1024 * 1024 else { continue }
                let reportedBytes = disk.isDockerRaw
                    ? dockerRawRemainingBytes(rawDiskBytes: stats.bytes, reclaimableBytes: dockerReclaimableBytes)
                    : stats.bytes
                guard reportedBytes >= 20 * 1024 * 1024 else { continue }
                let detailText: String
                if disk.isDockerRaw && dockerReclaimableBytes > 0 {
                    detailText = "Docker.raw 实占 \(ByteFmt.string(stats.bytes))（其中 \(ByteFmt.string(dockerReclaimableBytes)) 已拆出可直接 prune 清理，余下镜像与卷仅透视）"
                } else {
                    detailText = "\(disk.desc) · \(stats.files) 个文件"
                }
                items.append(JunkItem(
                    id: "containerdisk:\(url.path)",
                    name: disk.title,
                    detail: detailText,
                    path: url.path,
                    category: .aiAndContainers,
                    risk: .reportOnly,
                    sizeBytes: reportedBytes,
                    fileCount: stats.files,
                    actionKind: .reportOnly,
                    isSelected: false
                ))
            }
        }

        return items.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    // MARK: - 2. System Data Unpacked (Cleanable + Read-Only Explanations)

    static func scanSystemDataUnpacked(
        homeURL: URL,
        precomputedUnavailableSims: UnavailableSimulatorsInfo? = nil
    ) async -> [JunkItem] {
        var items: [JunkItem] = []

        // 2a. Cleanable developer / system data caches that are commonly trapped inside System Data
        let cleanableTargets: [(String, String, String, RiskLevel, Int64)] = [
            ("Xcode SwiftUI Previews 缓存", "Library/Developer/Xcode/UserData/Previews", "Xcode 画布预览沙盒副本，随时可重建", .safe, 10 * 1024 * 1024),
            ("Swift Package Manager 缓存", "Library/Caches/org.swift.swiftpm", "SwiftPM 源码包与仓库缓存", .safe, 5 * 1024 * 1024),
            ("SwiftPM 共享缓存", "Library/org.swift.swiftpm", "SwiftPM 持久化依赖缓存", .developer, 10 * 1024 * 1024),
            ("Playwright 浏览器内核缓存", "Library/Caches/ms-playwright", "自动化测试下载的 Chromium/WebKit 内核", .safe, 20 * 1024 * 1024),
            ("Cypress 测试浏览器缓存", "Library/Caches/Cypress", "Cypress 前端端到端测试运行缓存", .safe, 20 * 1024 * 1024),
            ("Parallels 虚拟机系统安装镜像缓存", "Library/Parallels/Downloads", "Parallels 自动下载的 Windows/Linux 系统 ISO 镜像，系统装完后通常可安全删除", .caution, 50 * 1024 * 1024)
        ]
        for (name, rel, desc, risk, minBytes) in cleanableTargets {
            let url = homeURL.appendingPathComponent(rel)
            guard FastDiskSizer.isRealDirectory(path: url.path) else { continue }
            let stats = FastDiskSizer.measure(url: url, isCancelled: { Task.isCancelled })
            guard stats.bytes >= minBytes else { continue }
            items.append(JunkItem(
                id: "sysdata:\(url.path)",
                name: name,
                detail: "\(desc) · \(stats.files) 个文件",
                path: url.path,
                category: .systemData,
                risk: risk,
                sizeBytes: stats.bytes,
                fileCount: stats.files,
                actionKind: .deleteContents,
                isSelected: risk.defaultSelected
            ))
        }

        // 2b. Unavailable iOS Simulators (`xcrun simctl delete unavailable`)
        let unavailableInfo: UnavailableSimulatorsInfo
        if let pre = precomputedUnavailableSims {
            unavailableInfo = pre
        } else {
            unavailableInfo = await probeUnavailableSimulatorInfo(homeURL: homeURL)
        }
        if !unavailableInfo.udids.isEmpty && unavailableInfo.totalBytes >= 5 * 1024 * 1024 {
            let devicesRoot = homeURL.appendingPathComponent("Library/Developer/CoreSimulator/Devices")
            items.append(JunkItem(
                id: "simctl:unavailable",
                name: "不可用 iOS 模拟器（\(unavailableInfo.udids.count) 个）",
                detail: "旧版 Xcode 遗留的失效模拟器实例，安全执行 `xcrun simctl delete unavailable` 回收",
                path: devicesRoot.path,
                category: .systemData,
                risk: .safe,
                sizeBytes: unavailableInfo.totalBytes,
                fileCount: unavailableInfo.udids.count,
                actionKind: .runSafeCommand,
                safeCommand: .simctlDeleteUnavailable,
                isSelected: true
            ))
        }

        // 2c. Read-only System Data heavy hitters (explain why macOS "System Data" is huge without risking data loss!)
        let assetsV2Root = resolveAssetsV2Root()
        let simulatorRuntimeAssetName = "com_apple_MobileAsset_iOSSimulatorRuntime"

        // iOS / watchOS Simulator Runtimes: measure actual physical backing images on disk
        // (AssetsV2 compressed DMG + legacy CoreSimulator/Images), with statfs fallback on mounted Volumes
        // so XDEV never silently reports 0 B and physical SSD usage is never double-counted!
        let simRuntimeInfo = measureSimulatorRuntimesPhysical(assetsV2Root: assetsV2Root)
        if simRuntimeInfo.bytes >= 200 * 1024 * 1024 {
            items.append(JunkItem(
                id: "report:coresimulator-runtimes",
                name: "CoreSimulator 系统运行时镜像",
                detail: "\(simRuntimeInfo.detail) · \(simRuntimeInfo.files) 个文件",
                path: simRuntimeInfo.primaryPath,
                category: .systemData,
                risk: .reportOnly,
                sizeBytes: simRuntimeInfo.bytes,
                fileCount: simRuntimeInfo.files,
                actionKind: .reportOnly,
                isSelected: false
            ))
        }

        // macOS System Assets (AssetsV2 excluding iOS Simulator Runtime already reported above)
        if let assetsRoot = assetsV2Root {
            let assetsStats = FastDiskSizer.measureExcludingTopLevelChildren(
                at: assetsRoot,
                excludingNames: [simulatorRuntimeAssetName],
                isCancelled: { Task.isCancelled }
            )
            if assetsStats.bytes >= 200 * 1024 * 1024 {
                items.append(JunkItem(
                    id: "report:\(assetsRoot.path)",
                    name: "macOS 系统模型与扩展资产 (AssetsV2)",
                    detail: "Siri / Apple Intelligence 语音语言模型、Metal 工具链与开发文档等系统资产，仅透视展示 · \(assetsStats.files) 个文件",
                    path: assetsRoot.path,
                    category: .systemData,
                    risk: .reportOnly,
                    sizeBytes: assetsStats.bytes,
                    fileCount: assetsStats.files,
                    actionKind: .reportOnly,
                    isSelected: false
                ))
            }
        }

        var reportTargets: [(String, URL, String, Int64)] = [
            ("iOS / iPad 设备本地备份", homeURL.appendingPathComponent("Library/Application Support/MobileSync/Backup"), "受保护备份目录，仅透视展示；如需清理请在访达设备管理中移除", 50 * 1024 * 1024),
            ("macOS 4K 动态航拍屏保与壁纸视频", URL(fileURLWithPath: "/Library/Application Support/com.apple.idleassetsd/Customer"), "系统下载的 4K 动态航拍屏保 .mov（常占 10~30 GB，可在「系统设置 → 墙纸/屏幕保护程序」管理，仅透视展示）", 200 * 1024 * 1024),
            ("UTM 虚拟机镜像", homeURL.appendingPathComponent("Library/Containers/com.utmapp.UTM/Data/Documents"), "本地虚拟机磁盘文件，仅透视展示", 200 * 1024 * 1024),
            ("Parallels 虚拟机镜像", homeURL.appendingPathComponent("Parallels"), "Parallels 虚拟机磁盘文件，仅透视展示", 200 * 1024 * 1024),
            ("VMware 虚拟机镜像", homeURL.appendingPathComponent("Virtual Machines.localized"), "VMware Fusion 虚拟机磁盘文件，仅透视展示", 200 * 1024 * 1024),
            ("macOS 虚拟内存与休眠镜像", URL(fileURLWithPath: "/private/var/vm"), "系统动态管理的 Swap 与 sleepimage，重启后自动回收，仅透视展示", 100 * 1024 * 1024)
        ]

        // Current user's /private/var/folders cache & temp directories (via zero-subprocess Darwin confstr!)
        if let darwinCache = darwinConfstrPath(_CS_DARWIN_USER_CACHE_DIR) {
            reportTargets.append((
                "系统用户级临时缓存 (var/folders)",
                URL(fileURLWithPath: darwinCache),
                "macOS 系统与进程运行时临时缓存，重启或系统空闲时会自动回收，仅透视展示",
                50 * 1024 * 1024
            ))
        }

        for (title, url, desc, minBytes) in reportTargets {
            guard FileManager.default.fileExists(atPath: url.path),
                  !FastDiskSizer.isSymbolicLink(path: url.path) else { continue }
            let stats = FastDiskSizer.measure(url: url, isCancelled: { Task.isCancelled })
            guard stats.bytes >= minBytes else { continue }
            items.append(JunkItem(
                id: "report:\(url.path)",
                name: title,
                detail: "\(desc) · \(stats.files) 个文件",
                path: url.path,
                category: .systemData,
                risk: .reportOnly,
                sizeBytes: stats.bytes,
                fileCount: stats.files,
                actionKind: .reportOnly,
                isSelected: false
            ))
        }

        return items.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    static func resolveAssetsV2Root() -> URL? {
        let candidates = [
            "/System/Volumes/Data/System/Library/AssetsV2",
            "/System/Library/AssetsV2"
        ]
        for path in candidates where FastDiskSizer.isRealDirectory(path: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    /// Measures real physical SSD usage of iOS/watchOS/tvOS Simulator runtimes:
    /// 1. Physical MobileAsset backing DMGs in `AssetsV2/com_apple_MobileAsset_iOSSimulatorRuntime`
    /// 2. Legacy Xcode runtime DMGs in `/Library/Developer/CoreSimulator/Images`
    /// 3. Fallback `statfs` on mounted volumes under `/Library/Developer/CoreSimulator/Volumes` if (1)+(2) are empty
    static func measureSimulatorRuntimesPhysical(
        assetsV2Root: URL?,
        legacyImagesDir: URL = URL(fileURLWithPath: "/Library/Developer/CoreSimulator/Images"),
        mountedVolumesDir: URL = URL(fileURLWithPath: "/Library/Developer/CoreSimulator/Volumes")
    ) -> (bytes: Int64, files: Int, primaryPath: String, detail: String) {
        var totalBytes: Int64 = 0
        var totalFiles = 0
        var primaryPath = mountedVolumesDir.path

        if let assetsRoot = assetsV2Root {
            let simAssets = assetsRoot.appendingPathComponent("com_apple_MobileAsset_iOSSimulatorRuntime")
            if FastDiskSizer.isRealDirectory(path: simAssets.path) {
                let st = FastDiskSizer.measure(url: simAssets, isCancelled: { Task.isCancelled })
                if st.bytes > 0 {
                    totalBytes += st.bytes
                    totalFiles += st.files
                    primaryPath = simAssets.path
                }
            }
        }

        if FastDiskSizer.isRealDirectory(path: legacyImagesDir.path) {
            let st = FastDiskSizer.measure(url: legacyImagesDir, isCancelled: { Task.isCancelled })
            if st.bytes > 0 {
                totalBytes += st.bytes
                totalFiles += st.files
                if primaryPath == mountedVolumesDir.path {
                    primaryPath = legacyImagesDir.path
                }
            }
        }

        if totalBytes > 0 {
            return (
                totalBytes,
                totalFiles,
                primaryPath,
                "已安装的 iOS/watchOS 模拟器底层镜像（可在 Xcode → Settings → Components 管理，仅透视展示）"
            )
        }

        // Fallback: measure separately mounted read-only runtime APFS volumes via statfs (avoids XDEV 0 B bug)
        if let parentDev = FastDiskSizer.deviceID(path: mountedVolumesDir.path),
           let children = try? FileManager.default.contentsOfDirectory(
               at: mountedVolumesDir,
               includingPropertiesForKeys: nil,
               options: [.skipsHiddenFiles]
           ) {
            var mountedCount = 0
            for child in children {
                if let used = FastDiskSizer.mountedVolumeUsedBytes(at: child.path, parentDeviceID: parentDev) {
                    totalBytes += used
                    mountedCount += 1
                }
            }
            if totalBytes > 0 {
                return (
                    totalBytes,
                    mountedCount,
                    mountedVolumesDir.path,
                    "已挂载的 \(mountedCount) 个 iOS/watchOS 模拟器运行时卷（可在 Xcode → Settings → Components 管理，仅透视展示）"
                )
            }
        }

        return (0, 0, mountedVolumesDir.path, "")
    }

    // MARK: - Ollama Manifest Parser (Pure & Unit-Testable)

    static func isValidOllamaModelName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 180, !name.hasPrefix("-") else { return false }
        return name.unicodeScalars.allSatisfy { sc in
            CharacterSet.alphanumerics.contains(sc)
                || sc == "." || sc == "_" || sc == "-" || sc == ":" || sc == "/"
        }
    }

    static func parseOllamaModels(modelsRoot: URL) -> [OllamaModelInfo] {
        let canonicalModelsRoot = modelsRoot.resolvingSymlinksInPath().standardizedFileURL
        let manifestsRoot = canonicalModelsRoot.appendingPathComponent("manifests")
        let blobsRoot = canonicalModelsRoot.appendingPathComponent("blobs")
        guard FastDiskSizer.isRealDirectory(path: manifestsRoot.path) else { return [] }

        struct RawManifest {
            let modelName: String
            let manifestPath: String
            let digests: [(digest: String, size: Int64)]
        }

        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: manifestsRoot,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var rawManifests: [RawManifest] = []
        var digestRefCount: [String: Int] = [:]
        let manifestsPrefix = manifestsRoot.path.hasSuffix("/") ? manifestsRoot.path : manifestsRoot.path + "/"

        for case let fileURL as URL in enumerator {
            guard let rv = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  rv.isRegularFile == true, rv.isSymbolicLink != true else {
                continue
            }

            let resolvedFilePath = fileURL.resolvingSymlinksInPath().standardizedFileURL.path
            guard resolvedFilePath.hasPrefix(manifestsPrefix) else { continue }
            let relPath = String(resolvedFilePath.dropFirst(manifestsPrefix.count))
            let comps = relPath.split(separator: "/").map(String.init)
            // Expected layout: <registry>/<namespace>/<model>/<tag>
            guard comps.count >= 4 else { continue }
            let registry = comps[0]
            let namespace = comps[1]
            let model = comps[2]
            let tag = comps[3...].joined(separator: "/")

            let displayName: String
            if registry == "registry.ollama.ai" && namespace == "library" {
                displayName = "\(model):\(tag)"
            } else if registry == "registry.ollama.ai" {
                displayName = "\(namespace)/\(model):\(tag)"
            } else {
                displayName = "\(registry)/\(namespace)/\(model):\(tag)"
            }
            guard isValidOllamaModelName(displayName) else { continue }

            guard let data = try? Data(contentsOf: fileURL),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }

            var seenInModel = Set<String>()
            var entries: [(String, Int64)] = []

            func recordDigest(_ dict: [String: Any]) {
                guard let digest = dict["digest"] as? String, !digest.isEmpty,
                      seenInModel.insert(digest).inserted else { return }
                let jsonSize = (dict["size"] as? NSNumber)?.int64Value ?? 0
                let blobFile = blobsRoot.appendingPathComponent(digest.replacingOccurrences(of: ":", with: "-"))
                let actualSize = FastDiskSizer.isRegularFile(path: blobFile.path)
                    ? FastDiskSizer.measure(url: blobFile).bytes
                    : jsonSize
                entries.append((digest, max(actualSize, 0)))
                digestRefCount[digest, default: 0] += 1
            }

            if let config = json["config"] as? [String: Any] {
                recordDigest(config)
            }
            if let layers = json["layers"] as? [[String: Any]] {
                for layer in layers {
                    recordDigest(layer)
                }
            }

            rawManifests.append(RawManifest(
                modelName: displayName,
                manifestPath: fileURL.path,
                digests: entries
            ))
        }

        return rawManifests.map { raw in
            let total = raw.digests.reduce(Int64(0)) { $0 + $1.size }
            let unique = raw.digests.reduce(Int64(0)) { acc, item in
                acc + ((digestRefCount[item.digest] ?? 0) == 1 ? item.size : 0)
            }
            return OllamaModelInfo(
                modelName: raw.modelName,
                totalBytes: total,
                uniqueBytes: unique,
                manifestPath: raw.manifestPath,
                layerCount: raw.digests.count
            )
        }.sorted { $0.totalBytes > $1.totalBytes }
    }

    // MARK: - Docker CLI Safe Probe

    static func resolveExecutable(_ candidates: [String]) -> String? {
        let fm = FileManager.default
        return candidates.first { fm.isExecutableFile(atPath: $0) }
    }

    private static func probeDockerReclaimable() async -> [JunkItem] {
        guard let dockerBin = resolveExecutable([
            "/opt/homebrew/bin/docker",
            "/usr/local/bin/docker",
            "/Applications/Docker.app/Contents/Resources/bin/docker"
        ]) else { return [] }

        guard let output = await runSubprocessAsync(
            executable: dockerBin,
            arguments: ["system", "df", "--format", "{{json .}}"],
            timeoutSeconds: 2.5
        ) else { return [] }

        let parsed = parseDockerSystemDF(output)
        var items: [JunkItem] = []

        if parsed.buildCacheReclaimable >= 20 * 1024 * 1024 {
            items.append(JunkItem(
                id: "docker:buildcache",
                name: "Docker 构建缓存 (BuildKit)",
                detail: "可安全回收的镜像层构建缓存（不影响正在运行的容器与数据卷）",
                path: dockerBin,
                category: .aiAndContainers,
                risk: .developer,
                sizeBytes: parsed.buildCacheReclaimable,
                fileCount: 1,
                actionKind: .runSafeCommand,
                safeCommand: .dockerBuilderPrune,
                isSelected: false
            ))
        }

        if let danglingOut = await runSubprocessAsync(
            executable: dockerBin,
            arguments: ["images", "-f", "dangling=true", "--format", "{{.Size}}"],
            timeoutSeconds: 2.0
        ) {
            let lines = danglingOut.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            let danglingBytes = lines.reduce(Int64(0)) { $0 + parseHumanBytes($1) }
            if danglingBytes >= 20 * 1024 * 1024 {
                items.append(JunkItem(
                    id: "docker:danglingimages",
                    name: "Docker 悬空无标签镜像 (<none>)",
                    detail: "\(lines.count) 个未被引用的孤立镜像层（不碰任何具名/运行中 Compose 镜像）",
                    path: dockerBin,
                    category: .aiAndContainers,
                    risk: .developer,
                    sizeBytes: danglingBytes,
                    fileCount: lines.count,
                    actionKind: .runSafeCommand,
                    safeCommand: .dockerImagePrune,
                    isSelected: false
                ))
            }
        }

        return items
    }

    struct DockerDFSummary: Equatable {
        var buildCacheReclaimable: Int64 = 0
        var imagesReclaimable: Int64 = 0
    }

    static func parseDockerSystemDF(_ jsonLines: String) -> DockerDFSummary {
        var summary = DockerDFSummary()
        for rawLine in jsonLines.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty,
                  let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = obj["Type"] as? String,
                  let reclaimableStr = obj["Reclaimable"] as? String else {
                continue
            }
            // Format is typically "4.21GB (95%)" or "512MB (100%)"
            let sizeToken = reclaimableStr.split(separator: " ").first.map(String.init) ?? reclaimableStr
            let bytes = parseHumanBytes(sizeToken)
            if type.lowercased().contains("build") {
                summary.buildCacheReclaimable = bytes
            } else if type.lowercased().contains("image") {
                summary.imagesReclaimable = bytes
            }
        }
        return summary
    }

    static func parseHumanBytes(_ raw: String) -> Int64 {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !cleaned.isEmpty else { return 0 }

        var numStr = ""
        var unitStr = ""
        for ch in cleaned {
            if ch.isNumber || ch == "." {
                if unitStr.isEmpty { numStr.append(ch) }
            } else if ch.isLetter {
                unitStr.append(ch)
            }
        }
        guard let value = Double(numStr), value > 0 else { return 0 }

        let multiplier: Double
        switch unitStr {
        case "TB", "TIB", "T": multiplier = 1_000_000_000_000
        case "GB", "GIB", "G": multiplier = 1_000_000_000
        case "MB", "MIB", "M": multiplier = 1_000_000
        case "KB", "KIB", "K": multiplier = 1_000
        case "B", "": multiplier = 1
        default: multiplier = 1
        }
        return Int64(value * multiplier)
    }

    // MARK: - Unavailable iOS Simulators Probe

    static func probeUnavailableSimulatorInfo(homeURL: URL) async -> UnavailableSimulatorsInfo {
        let devicesRoot = homeURL.appendingPathComponent("Library/Developer/CoreSimulator/Devices")
        guard FastDiskSizer.isRealDirectory(path: devicesRoot.path),
              FileManager.default.isExecutableFile(atPath: "/usr/bin/xcrun") else {
            return UnavailableSimulatorsInfo(udids: [], totalBytes: 0)
        }
        guard let out = await runSubprocessAsync(
            executable: "/usr/bin/xcrun",
            arguments: ["simctl", "list", "devices", "unavailable", "-j"],
            timeoutSeconds: 3.0
        ),
              let data = out.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let devicesMap = root["devices"] as? [String: [[String: Any]]] else {
            return UnavailableSimulatorsInfo(udids: [], totalBytes: 0)
        }

        var unavailableUDIDs = Set<String>()
        for (_, list) in devicesMap {
            for dev in list {
                if let udid = dev["udid"] as? String {
                    unavailableUDIDs.insert(udid)
                }
            }
        }
        guard !unavailableUDIDs.isEmpty else {
            return UnavailableSimulatorsInfo(udids: [], totalBytes: 0)
        }

        var totalBytes: Int64 = 0
        for udid in unavailableUDIDs {
            if Task.isCancelled { break }
            let dir = devicesRoot.appendingPathComponent(udid)
            totalBytes += FastDiskSizer.measure(url: dir, isCancelled: { Task.isCancelled }).bytes
        }
        return UnavailableSimulatorsInfo(udids: unavailableUDIDs, totalBytes: totalBytes)
    }

    // MARK: - Helpers

    private static func formatHuggingFaceFolder(_ raw: String) -> String {
        let stripped: String
        if raw.hasPrefix("models--") {
            stripped = String(raw.dropFirst("models--".count))
        } else if raw.hasPrefix("datasets--") {
            stripped = "dataset: " + String(raw.dropFirst("datasets--".count))
        } else {
            stripped = raw
        }
        return stripped.replacingOccurrences(of: "--", with: "/")
    }

    private static func darwinConfstrPath(_ name: Int32) -> String? {
        let len = confstr(name, nil, 0)
        guard len > 1 else { return nil }
        var buf = [CChar](repeating: 0, count: len)
        guard confstr(name, &buf, len) > 0 else { return nil }
        let path = String(cString: buf)
        return path.isEmpty ? nil : path
    }

    /// Runs a read-only CLI probe on a GCD utility queue (never blocks Swift concurrency cooperative threads)
    /// with SIGTERM -> SIGKILL escalation and explicit pipe closure on timeout so zero threads or FDs leak.
    static func runSubprocessAsync(executable: String, arguments: [String], timeoutSeconds: Double) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let output = runSubprocessSync(
                    executable: executable,
                    arguments: arguments,
                    timeoutSeconds: timeoutSeconds
                )
                continuation.resume(returning: output)
            }
        }
    }

    private static func runSubprocessSync(executable: String, arguments: [String], timeoutSeconds: Double) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        let exitSem = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exitSem.signal() }

        do {
            try process.run()
        } catch {
            try? pipe.fileHandleForReading.close()
            try? pipe.fileHandleForWriting.close()
            return nil
        }

        final class DataBox: @unchecked Sendable { var data = Data() }
        let box = DataBox()
        let readDone = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            box.data = pipe.fileHandleForReading.readDataToEndOfFile()
            readDone.signal()
        }

        if exitSem.wait(timeout: .now() + timeoutSeconds) == .timedOut {
            process.terminate()
            if exitSem.wait(timeout: .now() + 0.25) == .timedOut && process.isRunning {
                kill(process.processIdentifier, SIGKILL)
                _ = exitSem.wait(timeout: .now() + 0.25)
            }
            try? pipe.fileHandleForReading.close()
            _ = readDone.wait(timeout: .now() + 0.25)
            return nil
        }
        _ = readDone.wait(timeout: .now() + 1.0)
        try? pipe.fileHandleForReading.close()
        guard process.terminationStatus == 0 else { return nil }
        return String(data: box.data, encoding: .utf8)
    }
}
