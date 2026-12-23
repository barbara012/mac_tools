import Foundation
import SwiftUI

// MARK: - WeChat Storage Access & Sub-Tabs

enum WeChatAccessState: Equatable, Sendable {
    case idle
    case scanning
    case ready
    case permissionDenied(String)
    case notInstalled
}

enum WeChatSubTab: String, CaseIterable, Identifiable {
    case overview = "空间体检"
    case videos = "视频画廊"
    case files = "文件雷达"
    case duplicates = "重复文件"
    case images = "明文图片"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: return "chart.pie.fill"
        case .videos: return "play.rectangle.fill"
        case .files: return "doc.text.fill"
        case .duplicates: return "square.on.square.fill"
        case .images: return "photo.stack.fill"
        }
    }
}

enum WeChatMediaKind: String, Codable, Sendable, CaseIterable {
    case video = "视频"
    case file = "文件"
    case image = "图片"

    var icon: String {
        switch self {
        case .video: return "film.fill"
        case .file: return "doc.fill"
        case .image: return "photo.fill"
        }
    }

    var color: Color {
        switch self {
        case .video: return Color(red: 0.98, green: 0.40, blue: 0.54)
        case .file: return Color(red: 0.24, green: 0.72, blue: 1.0)
        case .image: return Color(red: 0.14, green: 0.88, blue: 0.62)
        }
    }
}

enum WeChatFileSubFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case documents = "办公文档"
    case archives = "压缩与安装包"
    case creative = "设计 / 音频"
    case other = "其他"

    var id: String { rawValue }
}

enum WeChatAgeFilter: String, CaseIterable, Identifiable {
    case all = "全部时间"
    case olderThan3M = "3 个月前"
    case olderThan6M = "6 个月前"
    case olderThan1Y = "1 年前"

    var id: String { rawValue }

    var cutoffDate: Date? {
        let cal = Calendar.current
        let now = Date()
        switch self {
        case .all: return nil
        case .olderThan3M: return cal.date(byAdding: .month, value: -3, to: now)
        case .olderThan6M: return cal.date(byAdding: .month, value: -6, to: now)
        case .olderThan1Y: return cal.date(byAdding: .year, value: -1, to: now)
        }
    }
}

enum WeChatSortOrder: String, CaseIterable, Identifiable {
    case sizeDesc = "体积从大到小"
    case newest = "最新优先"
    case oldest = "最旧优先"

    var id: String { rawValue }
}

// MARK: - Media Item, Duplicate Group, Cache Item, Session Clues

struct WeChatMediaItem: Identifiable, Hashable, Sendable {
    let id: String // standardized path
    let name: String
    let path: String
    let sizeBytes: Int64
    let logicalBytes: Int64
    let modifiedDate: Date
    let monthKey: String
    let kind: WeChatMediaKind
    let fileExtension: String
    let accountID: String
    let sessionHash: String?
    let isLegacy: Bool
    var duplicateGroupID: String?
    var isSelected: Bool = false

    var url: URL { URL(fileURLWithPath: path) }

    var fileSubFilter: WeChatFileSubFilter {
        switch fileExtension {
        case "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "txt", "md", "csv", "rtf", "epub", "wps":
            return .documents
        case "zip", "rar", "7z", "tar", "gz", "bz2", "xz", "tgz", "dmg", "pkg", "apk", "ipa", "iso", "exe", "msi", "deb":
            return .archives
        case "psd", "ai", "sketch", "fig", "xd", "indd", "svg", "eps", "raw", "cr2", "dng", "mp3", "m4a", "wav", "flac", "aac", "ogg", "aiff":
            return .creative
        default:
            return .other
        }
    }
}

struct WeChatDuplicateGroup: Identifiable, Hashable, Sendable {
    let id: String // hash key
    let representativeName: String
    let kind: WeChatMediaKind
    let singleFileBytes: Int64
    let itemIDs: [String] // ordered newest first

    var redundantBytes: Int64 {
        guard itemIDs.count > 1 else { return 0 }
        return singleFileBytes * Int64(itemIDs.count - 1)
    }
}

struct WeChatCacheItem: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let detail: String
    let path: String
    let sizeBytes: Int64
    let fileCount: Int
    let accountID: String
    let deleteContentsOnly: Bool
    var isSelected: Bool = true

    var url: URL { URL(fileURLWithPath: path) }
}

struct WeChatSessionCluster: Identifiable, Hashable, Sendable {
    let id: String // accountID + sessionHash
    let sessionHash: String
    let accountID: String
    let folderPath: String
    let totalBytes: Int64
    let encryptedBytes: Int64
    let plaintextBytes: Int64
    let fileCount: Int
    let oldestDate: Date
    let newestDate: Date
    let sampleNames: [String]
}

struct WeChatAccountSummary: Identifiable, Hashable, Sendable {
    let id: String // folder name e.g. wxid_xxx or 32-char hash
    let displayName: String
    let rootPath: String
    let isLegacy3x: Bool
    let totalBytes: Int64
}

struct WeChatStorageBreakdown: Sendable {
    let totalBytes: Int64
    let videoBytes: Int64
    let videoCount: Int
    let fileBytes: Int64
    let fileCount: Int
    let imageBytes: Int64
    let imageCount: Int
    let encryptedAttachBytes: Int64
    let encryptedAttachCount: Int
    let safeCacheBytes: Int64
    let safeCacheCount: Int
    let databaseBytes: Int64
    let databaseCount: Int
    let legacyBackupBytes: Int64
    let legacyBackupPaths: [String]
    let otherBytes: Int64

    static let empty = WeChatStorageBreakdown(
        totalBytes: 0,
        videoBytes: 0,
        videoCount: 0,
        fileBytes: 0,
        fileCount: 0,
        imageBytes: 0,
        imageCount: 0,
        encryptedAttachBytes: 0,
        encryptedAttachCount: 0,
        safeCacheBytes: 0,
        safeCacheCount: 0,
        databaseBytes: 0,
        databaseCount: 0,
        legacyBackupBytes: 0,
        legacyBackupPaths: [],
        otherBytes: 0
    )
}

struct WeChatScanReport: Sendable {
    let scannedRootPath: String
    let wechatVersion: String?
    let accounts: [WeChatAccountSummary]
    let breakdown: WeChatStorageBreakdown
    let videos: [WeChatMediaItem]
    let files: [WeChatMediaItem]
    let images: [WeChatMediaItem]
    let duplicateGroups: [WeChatDuplicateGroup]
    let cacheItems: [WeChatCacheItem]
    let sessionClusters: [WeChatSessionCluster]
    let scannedAt: Date
    let elapsedSeconds: Double

    static let empty = WeChatScanReport(
        scannedRootPath: "",
        wechatVersion: nil,
        accounts: [],
        breakdown: .empty,
        videos: [],
        files: [],
        images: [],
        duplicateGroups: [],
        cacheItems: [],
        sessionClusters: [],
        scannedAt: Date(),
        elapsedSeconds: 0
    )
}
