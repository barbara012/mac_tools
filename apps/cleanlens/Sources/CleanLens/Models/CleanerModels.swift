import Foundation
import SwiftUI

enum NavigationTab: String, CaseIterable, Identifiable {
    case overview = "智能总览"
    case deepClean = "深度清理"
    case uninstaller = "应用卸载"
    case spaceLens = "空间透视"
    case wechatSpace = "微信空间"
    case installers = "旧安装包"
    case history = "记录与安全"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.67percent"
        case .deepClean: return "sparkles"
        case .uninstaller: return "square.stack.3d.up.slash"
        case .spaceLens: return "chart.bar.doc.horizontal"
        case .wechatSpace: return "message.fill"
        case .installers: return "shippingbox"
        case .history: return "shield.lefthalf.filled"
        }
    }

    var accent: Color {
        switch self {
        case .overview: return ProDark.safeGreen
        case .deepClean: return ProDark.safeGreen
        case .uninstaller: return ProDark.reviewAmber
        case .spaceLens: return ProDark.manualGray
        case .wechatSpace: return ProDark.safeGreen
        case .installers: return ProDark.reviewAmber
        case .history: return ProDark.manualGray
        }
    }
}

enum DeletionMode: String, CaseIterable, Identifiable, Codable {
    case moveToTrash = "移至废纸篓（可恢复）"
    case permanentDelete = "彻底删除（立刻释放）"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .moveToTrash: return "移至废纸篓"
        case .permanentDelete: return "彻底删除"
        }
    }

    var icon: String {
        switch self {
        case .moveToTrash: return "trash"
        case .permanentDelete: return "flame.fill"
        }
    }
}

enum RiskLevel: String, Codable, CaseIterable, Comparable {
    case safe = "安全"
    case developer = "开发"
    case caution = "谨慎"
    case reportOnly = "仅透视"

    var sortOrder: Int {
        switch self {
        case .safe: return 0
        case .developer: return 1
        case .caution: return 2
        case .reportOnly: return 3
        }
    }

    static func < (lhs: RiskLevel, rhs: RiskLevel) -> Bool {
        lhs.sortOrder < rhs.sortOrder
    }

    var color: Color {
        switch self {
        case .safe: return ProDark.safeGreen
        case .developer: return ProDark.reviewAmber
        case .caution: return ProDark.cautionOrange
        case .reportOnly: return ProDark.manualGray
        }
    }

    var defaultSelected: Bool {
        self == .safe
    }
}

enum JunkCategory: String, CaseIterable, Identifiable, Codable {
    case appCaches = "应用与浏览器缓存"
    case devJunk = "开发者构建垃圾"
    case aiAndContainers = "AI 模型与容器"
    case systemData = "系统数据透视"
    case containerCaches = "沙盒容器缓存"
    case logsAndCrash = "系统日志与崩溃报告"
    case appLeftovers = "卸载残留（全目录）"
    case trashAndSnapshots = "废纸篓与本地快照"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .appCaches: return "internaldrive"
        case .devJunk: return "hammer.fill"
        case .aiAndContainers: return "cpu.fill"
        case .systemData: return "externaldrive.badge.timemachine"
        case .containerCaches: return "cube.box.fill"
        case .logsAndCrash: return "doc.text.magnifyingglass"
        case .appLeftovers: return "bandage.fill"
        case .trashAndSnapshots: return "trash.fill"
        }
    }

    var color: Color {
        switch self {
        case .appCaches: return ProDark.safeGreen
        case .devJunk: return ProDark.reviewAmber
        case .aiAndContainers: return ProDark.reviewAmber
        case .systemData: return ProDark.manualGray
        case .containerCaches: return ProDark.safeGreen
        case .logsAndCrash: return ProDark.safeGreen
        case .appLeftovers: return ProDark.cautionOrange
        case .trashAndSnapshots: return ProDark.safeGreen
        }
    }

    var subtitle: String {
        switch self {
        case .appCaches: return "应用临时缓存，清理后会在下次打开时按需重建"
        case .devJunk: return "Xcode、Gradle、npm、pip/uv、Homebrew、.cache 与编译产物"
        case .aiAndContainers: return "Ollama 逐模型、Hugging Face、LM Studio 与 Docker/OrbStack"
        case .systemData: return "SwiftPM、模拟器运行时、iOS 备份、虚拟机镜像与系统交换区"
        case .containerCaches: return "仅清理沙盒容器内的 Caches 目录，不碰文档与聊天数据库"
        case .logsAndCrash: return "系统与应用的旧日志文件及崩溃诊断报告"
        case .appLeftovers: return "跨 10+ 系统目录匹配已卸载软件遗留的偏好、容器、缓存与自启项"
        case .trashAndSnapshots: return "废纸篓文件与时间机器 APFS 本地快照"
        }
    }
}

/// Strictly allowlisted native CLI actions (never executes arbitrary shell strings).
enum SafeCommandAction: Hashable, Codable, Sendable {
    case ollamaRemoveModel(String)
    case simctlDeleteUnavailable
    case dockerBuilderPrune
    case dockerImagePrune
    case thinSnapshots(Int64)

    var commandString: String {
        switch self {
        case .ollamaRemoveModel(let model):
            return "ollama rm \(model)"
        case .simctlDeleteUnavailable:
            return "xcrun simctl delete unavailable"
        case .dockerBuilderPrune:
            return "docker builder prune -f"
        case .dockerImagePrune:
            return "docker image prune -f"
        case .thinSnapshots(let bytes):
            let amount = max(20_000_000_000, bytes)
            return "tmutil thinlocalsnapshots / \(amount) 4"
        }
    }
}

enum JunkActionKind: String, Codable {
    case deleteContents
    case deleteItem
    case deleteBundleOfPaths
    case emptyTrash
    case thinSnapshots
    case runSafeCommand
    case reportOnly
}

struct JunkItem: Identifiable, Hashable {
    let id: String
    let name: String
    let detail: String
    let path: String
    let extraPaths: [String]
    let category: JunkCategory
    let risk: RiskLevel
    let sizeBytes: Int64
    let fileCount: Int
    let actionKind: JunkActionKind
    let safeCommand: SafeCommandAction?
    var isSelected: Bool

    init(
        id: String,
        name: String,
        detail: String,
        path: String,
        extraPaths: [String] = [],
        category: JunkCategory,
        risk: RiskLevel,
        sizeBytes: Int64,
        fileCount: Int,
        actionKind: JunkActionKind,
        safeCommand: SafeCommandAction? = nil,
        isSelected: Bool
    ) {
        self.id = id
        self.name = name
        self.detail = detail
        self.path = path
        self.extraPaths = extraPaths
        self.category = category
        self.risk = risk
        self.sizeBytes = sizeBytes
        self.fileCount = fileCount
        self.actionKind = actionKind
        self.safeCommand = safeCommand
        self.isSelected = actionKind == .reportOnly ? false : isSelected
    }

    var isSelectable: Bool {
        actionKind != .reportOnly
    }

    var url: URL { URL(fileURLWithPath: path) }
    var allURLs: [URL] {
        var list = [url]
        list.append(contentsOf: extraPaths.map { URL(fileURLWithPath: $0) })
        return list
    }

    /// Formats a path for copy-paste-safe zsh/bash command previews: keeps `~/` unquoted so tilde expands,
    /// and applies POSIX single-quoting whenever a component contains spaces, quotes, or shell metacharacters.
    static func shellPathForPreview(_ raw: String, homePath: String = FileManager.default.homeDirectoryForCurrentUser.path) -> String {
        func quoteIfNeeded(_ s: String) -> String {
            let safe = !s.isEmpty && s.unicodeScalars.allSatisfy { sc in
                (sc.value >= 0x30 && sc.value <= 0x39)      // 0-9
                    || (sc.value >= 0x41 && sc.value <= 0x5A) // A-Z
                    || (sc.value >= 0x61 && sc.value <= 0x7A) // a-z
                    || sc == "/" || sc == "." || sc == "_" || sc == "-"
            }
            if safe { return s }
            return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }

        if raw == homePath {
            return "~"
        }
        if raw.hasPrefix(homePath + "/") {
            let rel = String(raw.dropFirst(homePath.count + 1))
            return "~/" + quoteIfNeeded(rel)
        }
        return quoteIfNeeded(raw)
    }

    func commandPreview(for mode: DeletionMode) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        func displayPath(_ raw: String) -> String {
            raw.hasPrefix(home) ? "~" + raw.dropFirst(home.count) : raw
        }

        switch actionKind {
        case .runSafeCommand:
            return safeCommand?.commandString ?? "执行安全系统命令"
        case .thinSnapshots:
            if let cmd = safeCommand {
                return cmd.commandString
            }
            let amount = max(20_000_000_000, sizeBytes)
            return "tmutil thinlocalsnapshots / \(amount) 4"
        case .emptyTrash:
            return "rm -rf ~/.Trash/*"
        case .deleteContents:
            return mode == .permanentDelete
                ? "rm -rf \(Self.shellPathForPreview(path, homePath: home))/*"
                : "移至废纸篓（保留目录结构）：\(displayPath(path))/*"
        case .deleteItem:
            return mode == .permanentDelete
                ? "rm -rf \(Self.shellPathForPreview(path, homePath: home))"
                : "移至废纸篓：\(displayPath(path))"
        case .deleteBundleOfPaths:
            let lines = allURLs.map { u in
                mode == .permanentDelete
                    ? "  rm -rf \(Self.shellPathForPreview(u.path, homePath: home))"
                    : "  移至废纸篓：\(displayPath(u.path))"
            }
            return lines.joined(separator: "\n")
        case .reportOnly:
            return "只读透视（安全保护，不执行自动删除）：\(displayPath(path))"
        }
    }
}

// MARK: - App Uninstaller Models

enum AppArtifactKind: String, CaseIterable, Identifiable {
    case appBundle = "应用程序本体"
    case appSupport = "应用支持数据"
    case caches = "缓存与网页存储"
    case preferences = "偏好设置 (.plist)"
    case containers = "沙盒与组容器"
    case launchAgents = "后台开机自启项"
    case logsAndState = "日志与窗口状态"
    case plugins = "插件与扩展"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .appBundle: return "app.badge"
        case .appSupport: return "folder.fill"
        case .caches: return "internaldrive"
        case .preferences: return "slider.horizontal.3"
        case .containers: return "cube.box.fill"
        case .launchAgents: return "bolt.circle.fill"
        case .logsAndState: return "doc.text"
        case .plugins: return "puzzlepiece.extension.fill"
        }
    }

    var color: Color {
        switch self {
        case .appBundle: return ProDark.destructiveRed
        case .appSupport: return ProDark.reviewAmber
        case .caches: return ProDark.safeGreen
        case .preferences: return ProDark.manualGray
        case .containers: return ProDark.reviewAmber
        case .launchAgents: return ProDark.cautionOrange
        case .logsAndState: return ProDark.manualGray
        case .plugins: return ProDark.manualGray
        }
    }
}

struct AppArtifact: Identifiable, Hashable {
    let id: String
    let name: String
    let path: String
    let kind: AppArtifactKind
    let sizeBytes: Int64
    var isSelected: Bool

    var url: URL { URL(fileURLWithPath: path) }
}

struct InstalledAppItem: Identifiable, Hashable {
    let id: String
    let name: String
    let bundleID: String
    let version: String
    let appPath: String
    let appSizeBytes: Int64
    let teamID: String?
    let lastUsedDate: Date?
    var isRunning: Bool
    var artifacts: [AppArtifact]
    var isScanningArtifacts: Bool

    var url: URL { URL(fileURLWithPath: appPath) }

    var isInputMethod: Bool {
        appPath.hasPrefix("/Library/Input Methods/")
            || appPath.contains("/Library/Input Methods/")
    }

    var associatedBytes: Int64 {
        artifacts.filter { $0.kind != .appBundle }.reduce(0) { $0 + $1.sizeBytes }
    }

    var totalBytes: Int64 {
        appSizeBytes + associatedBytes
    }

    var selectedArtifacts: [AppArtifact] {
        artifacts.filter { $0.isSelected }
    }

    var selectedTotalBytes: Int64 {
        selectedArtifacts.reduce(0) { $0 + $1.sizeBytes }
    }
}

struct DiskStatus {
    let totalBytes: Int64
    let availableImportantBytes: Int64
    let rawFreeBytes: Int64
    let purgeableBytes: Int64
    let usedBytes: Int64
    let volumeName: String

    var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(max(Double(usedBytes) / Double(totalBytes), 0), 1)
    }

    var freeFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(max(Double(rawFreeBytes) / Double(totalBytes), 0), 1)
    }

    var healthColor: Color {
        let gb = Double(rawFreeBytes) / 1_000_000_000.0
        if gb < 12 { return ProDark.destructiveRed }
        if gb < 28 { return ProDark.reviewAmber }
        return ProDark.safeGreen
    }

    var statusLabel: String {
        let gb = Double(rawFreeBytes) / 1_000_000_000.0
        if gb < 12 { return "空间紧缺" }
        if gb < 28 { return "空间偏紧" }
        return "空间充足"
    }

    static let empty = DiskStatus(
        totalBytes: 1,
        availableImportantBytes: 0,
        rawFreeBytes: 0,
        purgeableBytes: 0,
        usedBytes: 0,
        volumeName: "Macintosh HD"
    )
}

enum LargeFileKind: String, CaseIterable, Identifiable {
    case all = "全部"
    case installer = "安装包 / 压缩包"
    case video = "视频 / 媒体"
    case diskImage = "镜像 / 游戏"
    case other = "其他"

    var id: String { rawValue }
}

struct LargeFileItem: Identifiable, Hashable {
    let id: String
    let name: String
    let path: String
    let sizeBytes: Int64
    let modifiedDate: Date
    let kind: LargeFileKind
    var isSelected: Bool = false

    var url: URL { URL(fileURLWithPath: path) }
}

struct SpaceNode: Identifiable, Hashable, Codable {
    let id: String
    let name: String
    let path: String
    let sizeBytes: Int64
    let isDirectory: Bool
    let modifiedDate: Date

    var url: URL { URL(fileURLWithPath: path) }
}

struct CachedSpaceDirectory: Codable {
    let path: String
    let updatedAt: Date
    let nodes: [SpaceNode]
}

struct CleanupRecord: Identifiable, Codable {
    let id: UUID
    let date: Date
    let mode: DeletionMode
    let reclaimedBytes: Int64
    let itemCount: Int
    let summary: String
    let failedCount: Int
}

struct CleanProgress: Sendable {
    let currentItemName: String
    let subDetail: String
    let completed: Int
    let total: Int
    let reclaimedSoFar: Int64
    let liveDiskFreeBytes: Int64

    init(
        currentItemName: String,
        subDetail: String = "",
        completed: Int,
        total: Int,
        reclaimedSoFar: Int64,
        liveDiskFreeBytes: Int64 = DiskMetrics.currentDiskStatus().rawFreeBytes
    ) {
        self.currentItemName = currentItemName
        self.subDetail = subDetail
        self.completed = completed
        self.total = total
        self.reclaimedSoFar = reclaimedSoFar
        self.liveDiskFreeBytes = liveDiskFreeBytes
    }
}

enum ByteFmt {
    private static let lock = NSLock()
    private static let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.allowedUnits = [.useBytes, .useKB, .useMB, .useGB, .useTB]
        f.countStyle = .file
        f.includesUnit = true
        f.isAdaptive = true
        return f
    }()
    private static let relDateFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "zh_Hans_CN")
        f.unitsStyle = .short
        return f
    }()

    static func string(_ bytes: Int64) -> String {
        lock.lock()
        defer { lock.unlock() }
        return byteFormatter.string(fromByteCount: max(0, bytes))
    }

    static func compactGB(_ bytes: Int64) -> String {
        let b = Double(max(0, bytes))
        if b < 1_000_000_000.0 {
            let mb = b / 1_000_000.0
            if mb >= 10 {
                return String(format: "%.0f MB", mb)
            }
            return String(format: "%.1f MB", mb)
        }
        let gb = b / 1_000_000_000.0
        if gb >= 100 {
            return String(format: "%.0f GB", gb)
        } else if gb >= 10 {
            return String(format: "%.1f GB", gb)
        } else {
            return String(format: "%.2f GB", gb)
        }
    }

    static func relativeDate(_ date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return relDateFormatter.localizedString(for: date, relativeTo: Date())
    }
}
