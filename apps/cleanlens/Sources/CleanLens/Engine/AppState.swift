import AppKit
import Foundation
import SwiftUI

@MainActor
final class AppState: ObservableObject {
    @Published var selectedTab: NavigationTab = .overview
    @Published var diskStatus: DiskStatus = DiskMetrics.currentDiskStatus()
    @Published var memoryStatus: MemoryStatus = RAMMetrics.current()
    @Published var hasFullDiskAccess: Bool = DiskMetrics.hasFullDiskAccess()
    @Published var deletionMode: DeletionMode = .moveToTrash
    @Published var soundEnabled: Bool = true {
        didSet { SoundCue.isEnabled = soundEnabled }
    }
    @Published var celebrationResult: (reclaimed: String, subtitle: String)? = nil

    // Junk Scan (Live Streaming!)
    @Published var junkItems: [JunkItem] = []
    @Published var isScanningJunk: Bool = false
    @Published var scanProgressFraction: Double = 0
    @Published var scanStatusMessage: String = "点击「智能扫描」分析可释放空间"
    @Published var hasScannedJunk: Bool = false

    // App Uninstaller
    @Published var installedApps: [InstalledAppItem] = []
    @Published var selectedAppID: String?
    @Published var isScanningApps: Bool = false
    @Published var hasScannedApps: Bool = false

    // Space Lens (Persistent Disk Index Cache + Live Streaming!)
    @Published var spaceLensPath: URL = FileManager.default.homeDirectoryForCurrentUser
    @Published var spaceNodes: [SpaceNode] = []
    @Published var isScanningSpace: Bool = false
    @Published var spaceScanProgressText: String = ""
    @Published var spaceCacheUpdatedAt: Date? = nil
    private var spaceCache: [String: CachedSpaceDirectory] = [:]
    private var activeSpaceScanTask: Task<Void, Never>?

    // Large Files
    @Published var largeFiles: [LargeFileItem] = []
    @Published var isScanningLargeFiles: Bool = false
    @Published var largeFileThresholdMB: Int = 100
    @Published var includeLibraryInLargeFiles: Bool = false
    @Published var hasScannedLargeFiles: Bool = false

    // Installers
    @Published var installerFiles: [LargeFileItem] = []
    @Published var isScanningInstallers: Bool = false
    @Published var hasScannedInstallers: Bool = false

    // WeChat Space (Read-only media/file/cache analyzer — zero DB decryption!)
    @Published var wechatAccessState: WeChatAccessState = .idle
    @Published var wechatReport: WeChatScanReport = .empty
    @Published var wechatVideos: [WeChatMediaItem] = []
    @Published var wechatFiles: [WeChatMediaItem] = []
    @Published var wechatImages: [WeChatMediaItem] = []
    @Published var wechatCacheItems: [WeChatCacheItem] = []
    @Published var wechatScanStatus: String = ""
    @Published var selectedWeChatAccountID: String? = nil
    @Published var wechatCustomRootURL: URL? = nil

    // Cleaning state & toast
    @Published var isCleaning: Bool = false
    @Published var cleanProgress: CleanProgress?
    @Published var bannerMessage: String?
    @Published var bannerIsWarning: Bool = false
    @Published var bannerActionTitle: String? = nil
    var bannerActionHandler: (() -> Void)? = nil

    // History & Self-Updater
    @Published var history: [CleanupRecord] = []
    let updater = AppUpdater(appID: "cleanlens")

    private let scanner = DeepScanner()
    private let uninstaller = AppUninstaller()
    private let wechatScanner = WeChatStorageScanner()
    private let cleaner = SafeCleaner()
    private var monitorTimer: Timer?
    private var activeCleanTask: Task<Void, Never>?
    private var activeWeChatScanTask: Task<Void, Never>?
    private var activeScanGeneration: UInt64 = 0
    private var wechatItemIndex: [String: (kind: WeChatMediaKind, idx: Int)] = [:]

    init() {
        if let savedWeChatPath = UserDefaults.standard.string(forKey: "CleanLens.wechatCustomRootPath"),
           !savedWeChatPath.isEmpty {
            wechatCustomRootURL = URL(fileURLWithPath: savedWeChatPath)
        }
        refreshDiskStatus()
        loadPersistedSpaceCache()
        let homeStd = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        if let cachedHome = spaceCache[homeStd] {
            spaceNodes = cachedHome.nodes
            spaceCacheUpdatedAt = cachedHome.updatedAt
        }
        Task { [weak self] in
            guard let self else { return }
            self.history = await self.cleaner.loadHistory()
        }
        startDiskMonitorTimer()
        updater.scheduleAutomaticCheck()
    }

    deinit {
        monitorTimer?.invalidate()
    }

    private func startDiskMonitorTimer() {
        monitorTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshDiskStatus(checkFDA: false, onlyIfChanged: true)
            }
        }
        // Allow macOS timer coalescing & App Nap so background idle CPU stays ~0%
        timer.tolerance = 15
        monitorTimer = timer
    }

    func refreshDiskStatus(checkFDA: Bool = true, onlyIfChanged: Bool = false) {
        let newDisk = DiskMetrics.currentDiskStatus()
        if !onlyIfChanged
            || newDisk.volumeName != diskStatus.volumeName
            || abs(newDisk.rawFreeBytes - diskStatus.rawFreeBytes) >= 50_000_000
            || abs(newDisk.purgeableBytes - diskStatus.purgeableBytes) >= 50_000_000 {
            diskStatus = newDisk
        }

        // Only refresh RAM when app is active or foregrounded (or menu bar popover opens)
        if !onlyIfChanged || NSApp.isActive {
            let newMem = RAMMetrics.current()
            if !onlyIfChanged || abs(newMem.usedFraction - memoryStatus.usedFraction) >= 0.01 {
                memoryStatus = newMem
            }
        }

        if checkFDA {
            let fda = DiskMetrics.hasFullDiskAccess()
            if fda != hasFullDiskAccess {
                hasFullDiskAccess = fda
            }
        }
    }

    // MARK: - Computed Totals

    /// Total cleanable (selectable) junk bytes across all categories (excludes read-only System Data insights).
    var cleanableJunkBytes: Int64 {
        junkItems.filter(\.isSelectable).reduce(0) { $0 + $1.sizeBytes }
    }

    /// Total read-only System Data insight bytes (iOS backups, VMs, Docker.raw, swap, var/folders).
    var reportOnlyJunkBytes: Int64 {
        junkItems.filter { !$0.isSelectable }.reduce(0) { $0 + $1.sizeBytes }
    }

    /// Combined bytes across all scanned items (cleanable + read-only insights).
    var totalScannedJunkBytes: Int64 {
        junkItems.reduce(0) { $0 + $1.sizeBytes }
    }

    var totalJunkBytes: Int64 {
        cleanableJunkBytes
    }

    var safeJunkBytes: Int64 {
        junkItems.filter { $0.risk == .safe && $0.isSelectable }.reduce(0) { $0 + $1.sizeBytes }
    }

    var reviewJunkBytes: Int64 {
        junkItems.filter { ($0.risk == .developer || $0.risk == .caution) && $0.isSelectable }.reduce(0) { $0 + $1.sizeBytes }
    }

    func riskBreakdown(for category: JunkCategory) -> (safe: Int64, review: Int64, manual: Int64) {
        var safe: Int64 = 0
        var review: Int64 = 0
        var manual: Int64 = 0
        for item in junkItems where item.category == category {
            switch item.risk {
            case .safe: safe += item.sizeBytes
            case .developer, .caution: review += item.sizeBytes
            case .reportOnly: manual += item.sizeBytes
            }
        }
        return (safe, review, manual)
    }

    var selectedJunkItems: [JunkItem] {
        junkItems.filter { $0.isSelected && $0.isSelectable }
    }

    var selectedJunkBytes: Int64 {
        selectedJunkItems.reduce(0) { $0 + $1.sizeBytes }
    }

    var totalHistoryReclaimedBytes: Int64 {
        history.reduce(0) { $0 + $1.reclaimedBytes }
    }

    var selectedApp: InstalledAppItem? {
        guard let id = selectedAppID else { return nil }
        return installedApps.first { $0.id == id }
    }

    var wechatTotalBytes: Int64 {
        wechatReport.breakdown.totalBytes
    }

    var selectedWeChatMediaItems: [WeChatMediaItem] {
        wechatVideos.filter(\.isSelected) + wechatFiles.filter(\.isSelected) + wechatImages.filter(\.isSelected)
    }

    var selectedWeChatMediaBytes: Int64 {
        selectedWeChatMediaItems.reduce(0) { $0 + $1.sizeBytes }
    }

    var selectedWeChatCacheItems: [WeChatCacheItem] {
        wechatCacheItems.filter(\.isSelected)
    }

    var selectedWeChatCacheBytes: Int64 {
        selectedWeChatCacheItems.reduce(0) { $0 + $1.sizeBytes }
    }

    var wechatTotalRedundantBytes: Int64 {
        wechatReport.duplicateGroups.reduce(0) { $0 + $1.redundantBytes }
    }

    func weChatMediaItem(byID id: String) -> WeChatMediaItem? {
        guard let loc = wechatItemIndex[id] else { return nil }
        switch loc.kind {
        case .video: return loc.idx < wechatVideos.count ? wechatVideos[loc.idx] : nil
        case .file: return loc.idx < wechatFiles.count ? wechatFiles[loc.idx] : nil
        case .image: return loc.idx < wechatImages.count ? wechatImages[loc.idx] : nil
        }
    }

    private func rebuildWeChatItemIndex() {
        var index: [String: (kind: WeChatMediaKind, idx: Int)] = [:]
        index.reserveCapacity(wechatVideos.count + wechatFiles.count + wechatImages.count)
        for (i, v) in wechatVideos.enumerated() { index[v.id] = (.video, i) }
        for (i, f) in wechatFiles.enumerated() { index[f.id] = (.file, i) }
        for (i, img) in wechatImages.enumerated() { index[img.id] = (.image, i) }
        wechatItemIndex = index
    }

    func junkBytes(for category: JunkCategory) -> Int64 {
        junkItems.filter { $0.category == category }.reduce(0) { $0 + $1.sizeBytes }
    }

    func cleanableJunkBytes(for category: JunkCategory) -> Int64 {
        junkItems.filter { $0.category == category && $0.isSelectable }.reduce(0) { $0 + $1.sizeBytes }
    }

    func hasReportOnlyItems(in category: JunkCategory) -> Bool {
        junkItems.contains { $0.category == category && !$0.isSelectable }
    }

    func selectedJunkBytes(for category: JunkCategory) -> Int64 {
        junkItems.filter { $0.category == category && $0.isSelected && $0.isSelectable }.reduce(0) { $0 + $1.sizeBytes }
    }

    // MARK: - Selection Helpers

    func toggleJunkSelection(id: String) {
        if let idx = junkItems.firstIndex(where: { $0.id == id }), junkItems[idx].isSelectable {
            junkItems[idx].isSelected.toggle()
        }
    }

    func selectSafeOnly() {
        for idx in junkItems.indices {
            junkItems[idx].isSelected = (junkItems[idx].risk == .safe && junkItems[idx].isSelectable)
        }
    }

    func selectSafeAndDev() {
        for idx in junkItems.indices {
            junkItems[idx].isSelected = ((junkItems[idx].risk == .safe || junkItems[idx].risk == .developer) && junkItems[idx].isSelectable)
        }
    }

    func clearAllJunkSelection() {
        for idx in junkItems.indices {
            junkItems[idx].isSelected = false
        }
    }

    func setCategorySelection(_ category: JunkCategory, selected: Bool) {
        for idx in junkItems.indices where junkItems[idx].category == category {
            junkItems[idx].isSelected = selected && junkItems[idx].isSelectable
        }
    }

    // MARK: - Live Streaming Deep Scan

    func runSmartScan() {
        guard !isScanningJunk else { return }
        activeScanGeneration &+= 1
        let scanGen = activeScanGeneration
        isScanningJunk = true
        scanProgressFraction = 0.06
        scanStatusMessage = "正在多核并发扫描..."
        junkItems = []
        refreshDiskStatus()

        let start = Date()
        let totalCategories = Double(max(1, JunkCategory.allCases.count))
        Task { [weak self] in
            guard let self else { return }
            var completedCats = 0
            let finalItems = await self.scanner.scanAllJunk(
                progress: { [weak self] msg in
                    Task { @MainActor in
                        guard let self, self.isScanningJunk, self.activeScanGeneration == scanGen else { return }
                        self.scanStatusMessage = msg
                    }
                },
                onBatch: { [weak self] _, batch in
                    Task { @MainActor in
                        guard let self, self.isScanningJunk, self.activeScanGeneration == scanGen else { return }
                        completedCats += 1
                        self.scanProgressFraction = min(1.0, Double(completedCats) / totalCategories)
                        if !batch.isEmpty {
                            let existingIDs = Set(self.junkItems.map(\.id))
                            let fresh = batch.filter { !existingIDs.contains($0.id) }
                            if !fresh.isEmpty {
                                self.junkItems.append(contentsOf: fresh)
                                self.junkItems.sort { $0.sizeBytes > $1.sizeBytes }
                            }
                        }
                    }
                }
            )

            guard self.activeScanGeneration == scanGen else { return }
            let elapsed = String(format: "%.1f", Date().timeIntervalSince(start))
            self.junkItems = finalItems
            self.hasScannedJunk = true
            self.isScanningJunk = false
            self.scanProgressFraction = 1.0
            if self.reportOnlyJunkBytes > 0 {
                self.scanStatusMessage = "扫描完成（耗时 \(elapsed) 秒）· 可清理 \(ByteFmt.string(self.cleanableJunkBytes))，另透视系统占用 \(ByteFmt.string(self.reportOnlyJunkBytes))"
            } else {
                self.scanStatusMessage = "扫描完成（耗时 \(elapsed) 秒）· 发现 \(ByteFmt.string(self.cleanableJunkBytes))，安全推荐 \(ByteFmt.string(self.safeJunkBytes))"
            }
            self.refreshDiskStatus()
            SoundCue.playScanComplete()

            // Quietly pre-warm Space Lens cache in the background if missing or stale (> 15 min)
            let homeURL = FileManager.default.homeDirectoryForCurrentUser
            let homeKey = homeURL.standardizedFileURL.path
            let isStale = self.spaceCache[homeKey].map { Date().timeIntervalSince($0.updatedAt) > 900 } ?? true
            if isStale && !self.isScanningSpace {
                self.scanSpaceLens(at: homeURL, forceRefresh: true, silentBackground: true)
            }
        }
    }

    // MARK: - App Uninstaller Actions

    func scanInstalledAppsNow(force: Bool = false) {
        if hasScannedApps && !force { return }
        guard !isScanningApps else { return }
        isScanningApps = true

        Task { [weak self] in
            guard let self else { return }
            let apps = await self.uninstaller.scanInstalledApps()
            self.installedApps = apps
            self.hasScannedApps = true
            self.isScanningApps = false

            if let first = apps.first {
                if self.selectedAppID == nil || !apps.contains(where: { $0.id == self.selectedAppID }) {
                    self.selectInstalledApp(first.id)
                } else if let currentID = self.selectedAppID {
                    self.loadArtifacts(for: currentID)
                }
            }
        }
    }

    func selectInstalledApp(_ appID: String) {
        selectedAppID = appID
        loadArtifacts(for: appID)
    }

    func loadArtifacts(for appID: String) {
        guard let idx = installedApps.firstIndex(where: { $0.id == appID }) else { return }
        // If already loaded (>1 artifact) or currently scanning, skip
        if installedApps[idx].isScanningArtifacts { return }
        installedApps[idx].isScanningArtifacts = true
        let targetApp = installedApps[idx]
        let allAppsSnapshot = installedApps

        Task { [weak self] in
            guard let self else { return }
            let artifacts = await self.uninstaller.findAllArtifacts(for: targetApp, otherInstalledApps: allAppsSnapshot)
            if let freshIdx = self.installedApps.firstIndex(where: { $0.id == appID }) {
                self.installedApps[freshIdx].artifacts = artifacts
                self.installedApps[freshIdx].isScanningArtifacts = false
            }
        }
    }

    func toggleArtifact(appID: String, artifactID: String) {
        guard let appIdx = installedApps.firstIndex(where: { $0.id == appID }),
              let artIdx = installedApps[appIdx].artifacts.firstIndex(where: { $0.id == artifactID }) else { return }
        installedApps[appIdx].artifacts[artIdx].isSelected.toggle()
    }

    func setAppArtifactsSelection(appID: String, includeBundle: Bool, includeAssociated: Bool) {
        guard let appIdx = installedApps.firstIndex(where: { $0.id == appID }) else { return }
        for artIdx in installedApps[appIdx].artifacts.indices {
            let isBundle = installedApps[appIdx].artifacts[artIdx].kind == .appBundle
            installedApps[appIdx].artifacts[artIdx].isSelected = isBundle ? includeBundle : includeAssociated
        }
    }

    func uninstallSelectedApp(resetOnly: Bool) {
        guard let app = selectedApp, !isCleaning else { return }
        let targets: [AppArtifact] = resetOnly
            ? app.artifacts.filter { $0.kind != .appBundle && $0.isSelected }
            : app.selectedArtifacts

        guard !targets.isEmpty else {
            showBanner("请先勾选需要清理的关联项目", warning: true)
            return
        }

        isCleaning = true
        let mode = deletionMode
        cleanProgress = CleanProgress(
            currentItemName: app.name,
            subDetail: app.isRunning ? "正在安全退出 \(app.name)..." : "正在准备清理 \(targets.count) 处关联文件...",
            completed: 0,
            total: targets.count,
            reclaimedSoFar: 0
        )

        activeCleanTask = Task { [weak self] in
            guard let self else { return }

            // For macOS Input Methods: disable Carbon TIS input sources & embedded plugins first so HIToolbox won't respawn them.
            if !resetOnly && app.isInputMethod {
                self.cleanProgress = CleanProgress(
                    currentItemName: "正在停用输入法与内置插件：\(app.name)...",
                    completed: 0,
                    total: targets.count,
                    reclaimedSoFar: 0
                )
                AppUninstaller.disableInputSourcesIfNeeded(bundleID: app.bundleID)
                await Task.detached(priority: .userInitiated) {
                    AppUninstaller.disableEmbeddedPlugIns(at: app.appPath)
                }.value
            }

            // Gracefully close running app & embedded helpers/extensions first so they won't recreate plists/caches
            if app.isRunning || app.isInputMethod {
                self.cleanProgress = CleanProgress(
                    currentItemName: "正在安全退出 \(app.name)...",
                    completed: 0,
                    total: targets.count,
                    reclaimedSoFar: 0
                )
                _ = await AppUninstaller.terminateRunningApp(bundleID: app.bundleID, appPath: app.appPath)
            }

            let outcome = await self.cleaner.cleanAppArtifacts(targets, mode: mode) { [weak self] prog in
                Task { @MainActor in
                    self?.cleanProgress = prog
                }
            }
            self.activeCleanTask = nil

            let removedBundle = !resetOnly && !FileManager.default.fileExists(atPath: app.appPath)
            if removedBundle && app.isInputMethod {
                // Sweep any IME instance that macOS might have briefly respawned right before bundle removal
                await Task.detached(priority: .userInitiated) {
                    AppUninstaller.killProcessesInsideRemovedApp(appPath: app.appPath)
                }.value
            }

            let actionTitle = resetOnly ? "重置应用：\(app.name)" : "彻底卸载：\(app.name)"
            let record = CleanupRecord(
                id: UUID(),
                date: Date(),
                mode: mode,
                reclaimedBytes: outcome.reclaimedBytes,
                itemCount: outcome.succeededCount,
                summary: "\(actionTitle)（清理 \(outcome.succeededCount) 处关联文件）",
                failedCount: outcome.failedItems.count
            )
            self.history = await self.cleaner.appendHistory(record)
            self.markSpaceCacheStale()
            self.isCleaning = false
            self.cleanProgress = nil
            self.refreshDiskStatus()

            if removedBundle {
                self.installedApps.removeAll { $0.id == app.id }
                if let next = self.installedApps.first {
                    self.selectInstalledApp(next.id)
                } else {
                    self.selectedAppID = nil
                }
            } else {
                // Re-scan remaining artifacts after reset or partial failure
                self.loadArtifacts(for: app.id)
            }

            if outcome.failedItems.isEmpty {
                let baseSuffix = mode == .moveToTrash ? "已安全移至废纸篓，后台自启项已停用" : "空间已立刻彻底释放，后台自启项已停用"
                let suffix = (removedBundle && app.isInputMethod) ? "已停用系统输入源并彻底移除（如菜单栏残留图标，注销重登即可消失）" : baseSuffix
                SoundCue.playCleanSuccess()
                self.celebrationResult = (ByteFmt.string(outcome.reclaimedBytes), "\(actionTitle)完成（共 \(outcome.succeededCount) 项）· \(suffix)")
            } else {
                let firstErr = outcome.failedItems.first?.error ?? ""
                if firstErr.contains("App 管理") {
                    self.showBanner(
                        "\(actionTitle)已清理 \(outcome.succeededCount) 项，\(outcome.failedItems.count) 项需要「App 管理」权限：\(firstErr)",
                        warning: true,
                        actionTitle: "前往授权",
                        action: { [weak self] in self?.openAppManagementSettings() }
                    )
                } else {
                    self.showBanner("\(actionTitle)已清理 \(outcome.succeededCount) 项（\(ByteFmt.string(outcome.reclaimedBytes))），\(outcome.failedItems.count) 项跳过：\(firstErr)", warning: true)
                }
            }
        }
    }

    // MARK: - Space Lens (Instant Cache + Live Streaming + 2-Level Pre-Warm)

    /// Caps serialized nodes per directory so `space_cache.json` stays compact (< 150 KB instead of 15+ MB
    /// when a folder contains tens of thousands of tiny files like WeChat images).
    nonisolated static let maxPersistedNodesPerDirectory = 150
    nonisolated static let spaceCacheFreshTTL: TimeInterval = 180

    nonisolated static func compactSpaceCacheEntries(
        _ cache: [String: CachedSpaceDirectory],
        maxDirectories: Int = 40,
        maxNodesPerDirectory: Int = maxPersistedNodesPerDirectory
    ) -> [CachedSpaceDirectory] {
        cache.values
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(maxDirectories)
            .map { entry in
                CachedSpaceDirectory(
                    path: entry.path,
                    updatedAt: entry.updatedAt,
                    nodes: Array(entry.nodes.prefix(maxNodesPerDirectory))
                )
            }
    }

    nonisolated static func invalidateDescendantCaches(in cache: inout [String: CachedSpaceDirectory], under rootPath: String) {
        let prefix = rootPath == "/" ? "/" : (rootPath.hasSuffix("/") ? rootPath : rootPath + "/")
        let keysToRemove = cache.keys.filter { key in
            key != rootPath && key.hasPrefix(prefix)
        }
        for key in keysToRemove {
            cache.removeValue(forKey: key)
        }
    }

    nonisolated static func hasNewerAncestorCache(in cache: [String: CachedSpaceDirectory], for path: String, entryUpdatedAt: Date) -> Bool {
        var cursor = URL(fileURLWithPath: path).deletingLastPathComponent().standardizedFileURL.path
        var guardDepth = 0
        while guardDepth < 16 {
            guardDepth += 1
            if let ancestor = cache[cursor], ancestor.updatedAt > entryUpdatedAt.addingTimeInterval(2.0) {
                return true
            }
            if cursor == "/" || cursor.isEmpty { break }
            let next = URL(fileURLWithPath: cursor).deletingLastPathComponent().standardizedFileURL.path
            if next == cursor { break }
            cursor = next
        }
        return false
    }

    private var spaceCacheFileURL: URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/CleanLens")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("space_cache.json")
    }

    private func loadPersistedSpaceCache() {
        guard let data = try? Data(contentsOf: spaceCacheFileURL),
              let entries = try? JSONDecoder().decode([CachedSpaceDirectory].self, from: data) else {
            return
        }
        var dict: [String: CachedSpaceDirectory] = [:]
        for entry in entries {
            dict[entry.path] = entry
        }
        spaceCache = dict
    }

    private func persistSpaceCache() {
        let list = Self.compactSpaceCacheEntries(spaceCache)
        let dest = spaceCacheFileURL
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(list) {
                try? data.write(to: dest, options: .atomic)
            }
        }
    }

    private func markSpaceCacheStale() {
        for (key, entry) in spaceCache {
            spaceCache[key] = CachedSpaceDirectory(path: entry.path, updatedAt: .distantPast, nodes: entry.nodes)
        }
        persistSpaceCache()
    }

    func scanSpaceLens(at url: URL? = nil, forceRefresh: Bool = false, silentBackground: Bool = false) {
        let target = (url ?? spaceLensPath).standardizedFileURL
        let key = target.path

        if !silentBackground {
            spaceLensPath = target
        }

        // Clear stale descendant entries when refreshing a parent directory so parent/child sums never diverge!
        if forceRefresh {
            Self.invalidateDescendantCaches(in: &spaceCache, under: key)
        }

        // 1. Instant 0ms load from persistent cache (auto-refreshes if older than TTL or older than parent scan!)
        if let cached = spaceCache[key] {
            let parentIsNewer = Self.hasNewerAncestorCache(in: spaceCache, for: key, entryUpdatedAt: cached.updatedAt)
            if !silentBackground {
                spaceNodes = cached.nodes
                spaceCacheUpdatedAt = cached.updatedAt
            }
            if !forceRefresh && !parentIsNewer {
                if Date().timeIntervalSince(cached.updatedAt) < Self.spaceCacheFreshTTL {
                    isScanningSpace = false
                    spaceScanProgressText = ""
                    return
                }
            }
        } else if !silentBackground {
            spaceNodes = []
            spaceCacheUpdatedAt = nil
        }

        activeSpaceScanTask?.cancel()
        isScanningSpace = true
        spaceScanProgressText = "正在 12 核并发扫描..."

        let hadCachedForTarget = (spaceCache[key] != nil)
        activeSpaceScanTask = Task { [weak self] in
            guard let self else { return }
            var streamed: [SpaceNode] = []

            let finalNodes = await self.scanner.scanDirectoryChildrenStreaming(
                at: target,
                onNode: { [weak self] node, done, total in
                    Task { @MainActor in
                        guard let self, !Task.isCancelled else { return }
                        streamed.append(node)
                        streamed.sort { $0.sizeBytes > $1.sizeBytes }
                        self.spaceScanProgressText = "更新中 \(done)/\(total)"
                        // If no prior cache existed, stream live bubbles right onto the screen within 0.2s!
                        if !hadCachedForTarget && self.spaceLensPath.standardizedFileURL.path == key {
                            self.spaceNodes = streamed
                        }
                    }
                },
                onSubdirPrewarmed: { [weak self] subPath, subNodes in
                    Task { @MainActor in
                        guard let self else { return }
                        self.spaceCache[subPath] = CachedSpaceDirectory(
                            path: subPath,
                            updatedAt: Date(),
                            nodes: subNodes
                        )
                    }
                }
            )

            guard !Task.isCancelled else { return }
            let now = Date()
            self.spaceCache[key] = CachedSpaceDirectory(path: key, updatedAt: now, nodes: finalNodes)
            self.persistSpaceCache()

            if self.spaceLensPath.standardizedFileURL.path == key {
                self.spaceNodes = finalNodes
                self.spaceCacheUpdatedAt = now
            }
            self.isScanningSpace = false
            self.spaceScanProgressText = ""
        }
    }

    func scanLargeFilesNow() {
        guard !isScanningLargeFiles else { return }
        isScanningLargeFiles = true
        let threshold = largeFileThresholdMB
        let includeLib = includeLibraryInLargeFiles
        Task { [weak self] in
            guard let self else { return }
            let files = await self.scanner.scanLargeFiles(thresholdMB: threshold, includeLibrary: includeLib)
            self.largeFiles = files
            self.hasScannedLargeFiles = true
            self.isScanningLargeFiles = false
        }
    }

    func scanInstallersNow() {
        guard !isScanningInstallers else { return }
        isScanningInstallers = true
        Task { [weak self] in
            guard let self else { return }
            let files = await self.scanner.scanInstallersAndArchives()
            self.installerFiles = files
            self.hasScannedInstallers = true
            self.isScanningInstallers = false
        }
    }

    // MARK: - Junk & File Cleaning Actions

    func cancelCurrentClean() {
        activeCleanTask?.cancel()
        activeCleanTask = nil
    }

    func cleanSelectedJunk() {
        let targets = selectedJunkItems
        guard !targets.isEmpty, !isCleaning else { return }
        executeJunkCleanup(targets: targets, summaryTitle: "深度垃圾清理（\(targets.count) 项）")
    }

    func cleanSingleJunkItem(_ item: JunkItem) {
        guard item.isSelectable, !isCleaning else { return }
        executeJunkCleanup(targets: [item], summaryTitle: "单项清理：\(item.name)")
    }

    private func executeJunkCleanup(targets: [JunkItem], summaryTitle: String) {
        isCleaning = true
        let mode = deletionMode
        let freeBefore = DiskMetrics.currentDiskStatus().rawFreeBytes
        let hadSnapshotAction = targets.contains { $0.actionKind == .thinSnapshots }
        let expectsImmediateFreeGain = (mode == .permanentDelete)
            || targets.contains { $0.actionKind == .emptyTrash || $0.actionKind == .runSafeCommand }

        cleanProgress = CleanProgress(
            currentItemName: targets.first?.name ?? "准备清理",
            subDetail: "正在启动安全清理（共 \(targets.count) 项）...",
            completed: 0,
            total: targets.count,
            reclaimedSoFar: 0
        )

        activeCleanTask = Task { [weak self] in
            guard let self else { return }
            let outcome = await self.cleaner.cleanJunkItems(targets, mode: mode) { [weak self] prog in
                Task { @MainActor in
                    self?.cleanProgress = prog
                }
            }
            self.activeCleanTask = nil

            let record = CleanupRecord(
                id: UUID(),
                date: Date(),
                mode: mode,
                reclaimedBytes: outcome.reclaimedBytes,
                itemCount: outcome.succeededCount,
                summary: summaryTitle,
                failedCount: outcome.failedItems.count
            )
            self.history = await self.cleaner.appendHistory(record)
            self.markSpaceCacheStale()
            self.isCleaning = false
            self.cleanProgress = nil
            self.refreshDiskStatus()

            // Post-clean APFS snapshot reconciliation: detect when local snapshots hold deleted blocks
            let freeAfter = self.diskStatus.rawFreeBytes
            let actualFreeDelta = max(0, freeAfter - freeBefore)
            var snapshotHintCount = 0
            if expectsImmediateFreeGain && !hadSnapshotAction
                && outcome.reclaimedBytes >= 200 * 1024 * 1024
                && actualFreeDelta < outcome.reclaimedBytes / 2 {
                let snapshots = await Task.detached(priority: .utility) {
                    DiskMetrics.listLocalTimeMachineSnapshots()
                }.value
                snapshotHintCount = snapshots.count
            }

            if snapshotHintCount > 0 {
                SoundCue.playCleanSuccess()
                let reclaimed = outcome.reclaimedBytes
                self.showBanner(
                    "已清理 \(ByteFmt.string(reclaimed))，但磁盘可用空间仅增加 \(ByteFmt.string(actualFreeDelta))——检测到 \(snapshotHintCount) 个 APFS 本地快照正锁定已删数据块。",
                    warning: true,
                    actionTitle: "立即释放快照",
                    action: { [weak self] in
                        self?.thinAPFSSnapshotsNow(suggestedBytes: reclaimed)
                    }
                )
            } else if outcome.failedItems.isEmpty {
                let note = expectsImmediateFreeGain
                    ? "所有项目已彻底移除，硬盘可用空间已即时释放"
                    : "已安全移至废纸篓，随时可还原；清空废纸篓可立刻释放全部可用容量"
                SoundCue.playCleanSuccess()
                self.celebrationResult = (ByteFmt.string(outcome.reclaimedBytes), note)
            } else {
                SoundCue.playCleanSuccess()
                let firstErr = outcome.failedItems.first?.error ?? ""
                let detail = firstErr.isEmpty ? "" : "（\(firstErr)）"
                self.showBanner("已完成 \(outcome.succeededCount) 项（\(ByteFmt.string(outcome.reclaimedBytes))），\(outcome.failedItems.count) 项跳过\(detail)", warning: true)
            }

            self.runSmartScan()
        }
    }

    func thinAPFSSnapshotsNow(suggestedBytes: Int64 = 0) {
        guard !isCleaning else { return }
        bannerMessage = nil
        bannerActionTitle = nil
        bannerActionHandler = nil
        isCleaning = true

        let targetBytes = max(20_000_000_000, max(suggestedBytes, diskStatus.purgeableBytes))
        cleanProgress = CleanProgress(
            currentItemName: "APFS 本地快照瘦身",
            subDetail: "正在执行 tmutil thinlocalsnapshots / \(targetBytes) 4 ...",
            completed: 0,
            total: 1,
            reclaimedSoFar: 0
        )

        activeCleanTask = Task { [weak self] in
            guard let self else { return }
            let result = await self.cleaner.thinLocalSnapshotsNow(targetBytes: targetBytes)
            self.activeCleanTask = nil
            self.isCleaning = false
            self.cleanProgress = nil
            self.refreshDiskStatus()

            if result.ok {
                let record = CleanupRecord(
                    id: UUID(),
                    date: Date(),
                    mode: .permanentDelete,
                    reclaimedBytes: result.freedBytes,
                    itemCount: 1,
                    summary: "APFS 本地快照瘦身",
                    failedCount: 0
                )
                self.history = await self.cleaner.appendHistory(record)
                SoundCue.playCleanSuccess()
                if result.freedBytes > 0 {
                    self.celebrationResult = (ByteFmt.string(result.freedBytes), "APFS 本地快照已瘦身，被锁定的可用空间已正式归还系统")
                } else {
                    self.showBanner("APFS 快照瘦身命令已执行完成，macOS 将在后台逐步回收剩余块", warning: false)
                }
                self.runSmartScan()
            } else {
                self.showBanner("APFS 快照瘦身未返回成功，可能需要稍后重试或检查时间机器状态", warning: true)
            }
        }
    }

    func quickCleanSafeItemsFromMenuBar() {
        if !hasScannedJunk {
            runSmartScan()
            return
        }
        selectSafeOnly()
        cleanSelectedJunk()
    }

    func cleanSelectedLargeFiles(fromInstallers: Bool) {
        let source = fromInstallers ? installerFiles : largeFiles
        let selected = source.filter { $0.isSelected }
        guard !selected.isEmpty, !isCleaning else { return }
        isCleaning = true
        let mode = deletionMode
        let entries = selected.map { ($0.name, $0.url, $0.sizeBytes) }
        cleanProgress = CleanProgress(
            currentItemName: entries.first?.0 ?? "准备清理",
            subDetail: "正在准备处理 \(entries.count) 个文件...",
            completed: 0,
            total: entries.count,
            reclaimedSoFar: 0
        )

        activeCleanTask = Task { [weak self] in
            guard let self else { return }
            let outcome = await self.cleaner.cleanFiles(entries, mode: mode) { [weak self] prog in
                Task { @MainActor in
                    self?.cleanProgress = prog
                }
            }
            self.activeCleanTask = nil
            let title = fromInstallers ? "旧安装包清理" : "大文件清理"
            let record = CleanupRecord(
                id: UUID(),
                date: Date(),
                mode: mode,
                reclaimedBytes: outcome.reclaimedBytes,
                itemCount: outcome.succeededCount,
                summary: "\(title)（\(outcome.succeededCount) 个文件）",
                failedCount: outcome.failedItems.count
            )
            self.history = await self.cleaner.appendHistory(record)
            self.markSpaceCacheStale()
            self.isCleaning = false
            self.cleanProgress = nil
            self.refreshDiskStatus()

            let deletedIDs = Set(selected.map { $0.id })
            if fromInstallers {
                self.installerFiles.removeAll { deletedIDs.contains($0.id) && !FileManager.default.fileExists(atPath: $0.path) }
            } else {
                self.largeFiles.removeAll { deletedIDs.contains($0.id) && !FileManager.default.fileExists(atPath: $0.path) }
            }

            self.showBanner("\(title)完成：处理 \(outcome.succeededCount) 个文件，实测释放 \(ByteFmt.string(outcome.reclaimedBytes))", warning: !outcome.failedItems.isEmpty)
        }
    }

    func removeSpaceNode(_ node: SpaceNode) {
        guard !isCleaning else { return }
        isCleaning = true
        let mode = deletionMode
        cleanProgress = CleanProgress(
            currentItemName: node.name,
            subDetail: "正在准备\(mode.shortLabel)...",
            completed: 0,
            total: 1,
            reclaimedSoFar: 0
        )

        activeCleanTask = Task { [weak self] in
            guard let self else { return }
            let outcome = await self.cleaner.cleanFiles([(node.name, node.url, node.sizeBytes)], mode: mode) { [weak self] prog in
                Task { @MainActor in
                    self?.cleanProgress = prog
                }
            }
            self.activeCleanTask = nil
            if outcome.succeededCount > 0 {
                let record = CleanupRecord(
                    id: UUID(),
                    date: Date(),
                    mode: mode,
                    reclaimedBytes: outcome.reclaimedBytes,
                    itemCount: 1,
                    summary: "空间透视清理：\(node.name)",
                    failedCount: 0
                )
                self.history = await self.cleaner.appendHistory(record)
                self.spaceNodes.removeAll { $0.id == node.id }
                let curKey = self.spaceLensPath.standardizedFileURL.path
                self.spaceCache[curKey] = CachedSpaceDirectory(path: curKey, updatedAt: Date(), nodes: self.spaceNodes)
                self.persistSpaceCache()
                self.showBanner("已清理「\(node.name)」（实测释放 \(ByteFmt.string(outcome.reclaimedBytes))）", warning: false)
            } else {
                let msg = outcome.failedItems.first?.error ?? "无法删除该项目"
                self.showBanner("清理失败：\(msg)", warning: true)
            }
            self.isCleaning = false
            self.cleanProgress = nil
            self.refreshDiskStatus()
        }
    }

    // MARK: - WeChat Space Analyzer & Safe Cleanup

    func scanWeChatStorage(force: Bool = false) {
        if wechatAccessState == .scanning && !force { return }
        if wechatAccessState == .ready && !force { return }

        let probe = WeChatStorageScanner.probeRoots(customRoot: wechatCustomRootURL)
        switch probe {
        case .permissionDenied(let path):
            wechatAccessState = .permissionDenied(path)
            wechatScanStatus = ""
            return
        case .notFound:
            wechatAccessState = .notInstalled
            wechatScanStatus = ""
            return
        case .accessible(let roots):
            activeWeChatScanTask?.cancel()
            wechatAccessState = .scanning
            wechatScanStatus = "正在高速扫描微信目录..."

            activeWeChatScanTask = Task { [weak self] in
                guard let self else { return }
                let report = await self.wechatScanner.scan(roots: roots) { [weak self] msg in
                    Task { @MainActor in
                        self?.wechatScanStatus = msg
                    }
                }
                guard !Task.isCancelled else { return }
                self.wechatReport = report
                self.wechatVideos = report.videos
                self.wechatFiles = report.files
                self.wechatImages = report.images
                self.wechatCacheItems = report.cacheItems
                self.rebuildWeChatItemIndex()
                self.wechatAccessState = .ready
                self.wechatScanStatus = ""
                if let selAcc = self.selectedWeChatAccountID,
                   !report.accounts.contains(where: { $0.id == selAcc }) {
                    self.selectedWeChatAccountID = nil
                }
                SoundCue.playScanComplete()
            }
        }
    }

    func pickCustomWeChatFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择微信本地数据目录"
        panel.message = "请选择 com.tencent.xinWeChat 或 xwechat_files 目录以授权只读扫描"
        panel.prompt = "授权并扫描"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true

        let defaultContainer = URL(fileURLWithPath: WeChatStorageScanner.defaultContainerPath)
        let containersParent = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Containers")
        if FileManager.default.fileExists(atPath: defaultContainer.path) {
            panel.directoryURL = defaultContainer
        } else if FileManager.default.fileExists(atPath: containersParent.path) {
            panel.directoryURL = containersParent
        }

        if panel.runModal() == .OK, let url = panel.url {
            wechatCustomRootURL = url.standardizedFileURL
            UserDefaults.standard.set(url.standardizedFileURL.path, forKey: "CleanLens.wechatCustomRootPath")
            scanWeChatStorage(force: true)
        }
    }

    func toggleWeChatMediaSelection(id: String, kind: WeChatMediaKind) {
        switch kind {
        case .video:
            if let i = wechatVideos.firstIndex(where: { $0.id == id }) {
                wechatVideos[i].isSelected.toggle()
            }
        case .file:
            if let i = wechatFiles.firstIndex(where: { $0.id == id }) {
                wechatFiles[i].isSelected.toggle()
            }
        case .image:
            if let i = wechatImages.firstIndex(where: { $0.id == id }) {
                wechatImages[i].isSelected.toggle()
            }
        }
    }

    func toggleWeChatMediaSelectionByID(_ id: String) {
        guard let loc = wechatItemIndex[id] else { return }
        switch loc.kind {
        case .video:
            if loc.idx < wechatVideos.count { wechatVideos[loc.idx].isSelected.toggle() }
        case .file:
            if loc.idx < wechatFiles.count { wechatFiles[loc.idx].isSelected.toggle() }
        case .image:
            if loc.idx < wechatImages.count { wechatImages[loc.idx].isSelected.toggle() }
        }
    }

    func selectWeChatItems(ids: [String], selected: Bool) {
        let idSet = Set(ids)
        for i in wechatVideos.indices where idSet.contains(wechatVideos[i].id) {
            wechatVideos[i].isSelected = selected
        }
        for i in wechatFiles.indices where idSet.contains(wechatFiles[i].id) {
            wechatFiles[i].isSelected = selected
        }
        for i in wechatImages.indices where idSet.contains(wechatImages[i].id) {
            wechatImages[i].isSelected = selected
        }
    }

    func clearWeChatMediaSelection() {
        for i in wechatVideos.indices { wechatVideos[i].isSelected = false }
        for i in wechatFiles.indices { wechatFiles[i].isSelected = false }
        for i in wechatImages.indices { wechatImages[i].isSelected = false }
    }

    func selectSmartWeChatDuplicates() {
        var keepSet = Set<String>()
        var removeSet = Set<String>()
        for group in wechatReport.duplicateGroups {
            let liveIDs = group.itemIDs.filter { weChatMediaItem(byID: $0) != nil }
            guard liveIDs.count >= 2 else { continue }
            keepSet.insert(liveIDs[0])
            for dupID in liveIDs.dropFirst() {
                removeSet.insert(dupID)
            }
        }
        for i in wechatVideos.indices {
            if keepSet.contains(wechatVideos[i].id) { wechatVideos[i].isSelected = false }
            else if removeSet.contains(wechatVideos[i].id) { wechatVideos[i].isSelected = true }
        }
        for i in wechatFiles.indices {
            if keepSet.contains(wechatFiles[i].id) { wechatFiles[i].isSelected = false }
            else if removeSet.contains(wechatFiles[i].id) { wechatFiles[i].isSelected = true }
        }
        for i in wechatImages.indices {
            if keepSet.contains(wechatImages[i].id) { wechatImages[i].isSelected = false }
            else if removeSet.contains(wechatImages[i].id) { wechatImages[i].isSelected = true }
        }
        if !removeSet.isEmpty {
            showBanner("已自动保留每组最新 1 份，勾选了 \(removeSet.count) 个多余副本", warning: false)
        }
    }

    func toggleWeChatCacheSelection(id: String) {
        if let i = wechatCacheItems.firstIndex(where: { $0.id == id }) {
            wechatCacheItems[i].isSelected.toggle()
        }
    }

    func cleanSelectedWeChatMedia() {
        let selected = selectedWeChatMediaItems
        guard !selected.isEmpty, !isCleaning else { return }

        isCleaning = true
        let mode = deletionMode
        let entries = selected.map { ($0.name, $0.url, $0.sizeBytes) }
        cleanProgress = CleanProgress(
            currentItemName: entries.first?.0 ?? "微信媒体清理",
            subDetail: "正在安全清理 \(entries.count) 个微信文件（数据库锁定保护中）...",
            completed: 0,
            total: entries.count,
            reclaimedSoFar: 0
        )

        activeCleanTask = Task { [weak self] in
            guard let self else { return }
            let outcome = await self.cleaner.cleanFiles(entries, mode: mode, allowExternalVolumeMedia: true) { [weak self] prog in
                Task { @MainActor in
                    self?.cleanProgress = prog
                }
            }
            self.activeCleanTask = nil

            let record = CleanupRecord(
                id: UUID(),
                date: Date(),
                mode: mode,
                reclaimedBytes: outcome.reclaimedBytes,
                itemCount: outcome.succeededCount,
                summary: "微信媒体与文件清理（\(outcome.succeededCount) 项）",
                failedCount: outcome.failedItems.count
            )
            self.history = await self.cleaner.appendHistory(record)
            self.markSpaceCacheStale()
            self.isCleaning = false
            self.cleanProgress = nil
            self.refreshDiskStatus()

            // Remove deleted files immediately from live lists & rebuild O(1) index
            let deletedIDs = Set(selected.map(\.id))
            self.wechatVideos.removeAll { deletedIDs.contains($0.id) && !FileManager.default.fileExists(atPath: $0.path) }
            self.wechatFiles.removeAll { deletedIDs.contains($0.id) && !FileManager.default.fileExists(atPath: $0.path) }
            self.wechatImages.removeAll { deletedIDs.contains($0.id) && !FileManager.default.fileExists(atPath: $0.path) }
            self.rebuildWeChatItemIndex()

            if outcome.failedItems.isEmpty {
                let note = mode == .moveToTrash ? "已安全移至废纸篓，随时可还原；清空废纸篓可立刻释放容量" : "所选微信媒体已彻底移除，硬盘可用空间已即时释放"
                SoundCue.playCleanSuccess()
                self.celebrationResult = (ByteFmt.string(outcome.reclaimedBytes), note)
            } else {
                let firstErr = outcome.failedItems.first?.error ?? ""
                self.showBanner("微信清理完成 \(outcome.succeededCount) 项（\(ByteFmt.string(outcome.reclaimedBytes))），\(outcome.failedItems.count) 项跳过：\(firstErr)", warning: true)
            }

            self.scanWeChatStorage(force: true)
        }
    }

    func cleanSelectedWeChatCaches() {
        let selected = selectedWeChatCacheItems
        guard !selected.isEmpty, !isCleaning else { return }

        isCleaning = true
        let mode = deletionMode
        let junkTargets = selected.map { cache in
            JunkItem(
                id: cache.id,
                name: cache.name,
                detail: cache.detail,
                path: cache.path,
                category: .containerCaches,
                risk: .safe,
                sizeBytes: cache.sizeBytes,
                fileCount: cache.fileCount,
                actionKind: cache.deleteContentsOnly ? .deleteContents : .deleteItem,
                isSelected: true
            )
        }
        cleanProgress = CleanProgress(
            currentItemName: selected.first?.name ?? "微信缓存",
            subDetail: "正在安全清理 \(selected.count) 处微信缓存...",
            completed: 0,
            total: selected.count,
            reclaimedSoFar: 0
        )

        activeCleanTask = Task { [weak self] in
            guard let self else { return }
            let outcome = await self.cleaner.cleanJunkItems(junkTargets, mode: mode) { [weak self] prog in
                Task { @MainActor in
                    self?.cleanProgress = prog
                }
            }
            self.activeCleanTask = nil

            let record = CleanupRecord(
                id: UUID(),
                date: Date(),
                mode: mode,
                reclaimedBytes: outcome.reclaimedBytes,
                itemCount: outcome.succeededCount,
                summary: "微信安全缓存清理（\(outcome.succeededCount) 项）",
                failedCount: outcome.failedItems.count
            )
            self.history = await self.cleaner.appendHistory(record)
            self.markSpaceCacheStale()
            self.isCleaning = false
            self.cleanProgress = nil
            self.refreshDiskStatus()

            if outcome.failedItems.isEmpty {
                let note = mode == .moveToTrash ? "微信缓存已安全移至废纸篓，聊天记录完好无损" : "微信缓存已彻底清理，聊天记录完好无损"
                SoundCue.playCleanSuccess()
                self.celebrationResult = (ByteFmt.string(outcome.reclaimedBytes), note)
            } else {
                self.showBanner("微信缓存已清理 \(outcome.succeededCount) 项（\(ByteFmt.string(outcome.reclaimedBytes))），\(outcome.failedItems.count) 项跳过", warning: true)
            }

            self.scanWeChatStorage(force: true)
        }
    }

    func openWeChatApp() {
        let appURL = URL(fileURLWithPath: "/Applications/WeChat.app")
        if FileManager.default.fileExists(atPath: appURL.path) {
            NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
        } else {
            showBanner("未在「应用程序」中找到 WeChat.app", warning: true)
        }
    }

    // MARK: - macOS Utilities

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    func openAppManagementSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles") {
            NSWorkspace.shared.open(url)
        }
    }

    func showBanner(_ text: String, warning: Bool, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        bannerMessage = text
        bannerIsWarning = warning
        bannerActionTitle = actionTitle
        bannerActionHandler = action
        let duration: UInt64 = (actionTitle != nil) ? 10_000_000_000 : 6_500_000_000
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: duration)
            if self?.bannerMessage == text {
                self?.bannerMessage = nil
                self?.bannerActionTitle = nil
                self?.bannerActionHandler = nil
            }
        }
    }
}
