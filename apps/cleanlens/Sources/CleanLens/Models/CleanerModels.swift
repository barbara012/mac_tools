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
        case .overview: return Color(red: 0.0, green: 0.68, blue: 0.88)
        case .deepClean: return Color(red: 0.08, green: 0.72, blue: 0.56)
        case .uninstaller: return Color(red: 0.90, green: 0.30, blue: 0.38)
        case .spaceLens: return Color(red: 0.22, green: 0.50, blue: 0.96)
        case .wechatSpace: return Color(red: 0.12, green: 0.84, blue: 0.54)
        case .installers: return Color(red: 0.94, green: 0.52, blue: 0.12)
        case .history: return Color(red: 0.44, green: 0.38, blue: 0.92)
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

    var sortOrder: Int {
        switch self {
        case .safe: return 0
        case .developer: return 1
        case .caution: return 2
        }
    }

    static func < (lhs: RiskLevel, rhs: RiskLevel) -> Bool {
        lhs.sortOrder < rhs.sortOrder
    }

    var color: Color {
        switch self {
        case .safe: return Color(red: 0.12, green: 0.70, blue: 0.40)
        case .developer: return Color(red: 0.38, green: 0.42, blue: 0.94)
        case .caution: return Color(red: 0.92, green: 0.54, blue: 0.10)
        }
    }

    var defaultSelected: Bool {
        self == .safe
    }
}

enum JunkCategory: String, CaseIterable, Identifiable, Codable {
    case appCaches = "应用与浏览器缓存"
    case devJunk = "开发者构建垃圾"
    case containerCaches = "沙盒容器缓存"
    case logsAndCrash = "系统日志与崩溃报告"
    case appLeftovers = "卸载残留（全目录）"
    case trashAndSnapshots = "废纸篓与本地快照"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .appCaches: return "internaldrive"
        case .devJunk: return "hammer.fill"
        case .containerCaches: return "cube.box.fill"
        case .logsAndCrash: return "doc.text.magnifyingglass"
        case .appLeftovers: return "bandage.fill"
        case .trashAndSnapshots: return "trash.fill"
        }
    }

    var color: Color {
        switch self {
        case .appCaches: return Color(red: 0.0, green: 0.68, blue: 0.88)
        case .devJunk: return Color(red: 0.38, green: 0.42, blue: 0.94)
        case .containerCaches: return Color(red: 0.06, green: 0.70, blue: 0.62)
        case .logsAndCrash: return Color(red: 0.22, green: 0.50, blue: 0.96)
        case .appLeftovers: return Color(red: 0.94, green: 0.52, blue: 0.12)
        case .trashAndSnapshots: return Color(red: 0.90, green: 0.30, blue: 0.44)
        }
    }

    var subtitle: String {
        switch self {
        case .appCaches: return "应用临时缓存，清理后会在下次打开时按需重建"
        case .devJunk: return "Xcode、Gradle、npm、pip/uv、Homebrew、.cache 与 C++ 编译中间产物"
        case .containerCaches: return "仅清理沙盒容器内的 Caches 目录，不碰文档与聊天数据库"
        case .logsAndCrash: return "系统与应用的旧日志文件及崩溃诊断报告"
        case .appLeftovers: return "跨 10+ 系统目录匹配已卸载软件遗留的偏好、容器、缓存与自启项"
        case .trashAndSnapshots: return "废纸篓文件与时间机器 APFS 本地快照"
        }
    }
}

enum JunkActionKind: String, Codable {
    case deleteContents
    case deleteItem
    case deleteBundleOfPaths
    case emptyTrash
    case thinSnapshots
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
        self.isSelected = isSelected
    }

    var url: URL { URL(fileURLWithPath: path) }
    var allURLs: [URL] {
        var list = [url]
        list.append(contentsOf: extraPaths.map { URL(fileURLWithPath: $0) })
        return list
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
        case .appBundle: return .red
        case .appSupport: return .blue
        case .caches: return .cyan
        case .preferences: return .purple
        case .containers: return .teal
        case .launchAgents: return .orange
        case .logsAndState: return .gray
        case .plugins: return .indigo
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
        if gb < 12 { return Color(red: 0.92, green: 0.28, blue: 0.34) }
        if gb < 28 { return Color(red: 0.94, green: 0.56, blue: 0.14) }
        return Color(red: 0.0, green: 0.68, blue: 0.88)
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
