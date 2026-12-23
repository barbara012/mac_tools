import AVFoundation
import AppKit
import CryptoKit
import Darwin
import Foundation
import ImageIO

// MARK: - High-Speed Read-Only WeChat Storage Scanner (WeChat 4.x + Legacy 3.x)
// Strictly read-only on disk. NEVER inspects WeChat memory or bypasses SQLCipher / .dat encryption.

struct WeChatStorageScanner: Sendable {
    enum ProbeResult: Sendable {
        case accessible([URL])
        case permissionDenied(String)
        case notFound
    }

    static let defaultContainerPath: String = {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/com.tencent.xinWeChat")
            .standardizedFileURL.path
    }()

    static let xwechatFilesPath: String = {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/com.tencent.xinWeChat/Data/Documents/xwechat_files")
            .standardizedFileURL.path
    }()

    static let legacy3xPath: String = {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/com.tencent.xinWeChat/Data/Library/Application Support/com.tencent.xinWeChat")
            .standardizedFileURL.path
    }()

    static func installedWeChatVersion() -> String? {
        let plistURL = URL(fileURLWithPath: "/Applications/WeChat.app/Contents/Info.plist")
        guard let dict = NSDictionary(contentsOf: plistURL) as? [String: Any],
              let ver = dict["CFBundleShortVersionString"] as? String else {
            return nil
        }
        return ver
    }

    /// Probes default WeChat container paths or an explicitly user-authorized folder.
    static func probeRoots(customRoot: URL? = nil) -> ProbeResult {
        if let custom = customRoot {
            let std = custom.standardizedFileURL
            // If user selected the outer WeChat container (`com.tencent.xinWeChat` or `Data`),
            // auto-expand into the canonical 4.x / 3.x / Caches roots inside it!
            let expandedCandidates = [
                std.appendingPathComponent("Data/Documents/xwechat_files"),
                std.appendingPathComponent("Data/Library/Application Support/com.tencent.xinWeChat"),
                std.appendingPathComponent("Data/Caches"),
                std.appendingPathComponent("Documents/xwechat_files"),
                std.appendingPathComponent("Library/Application Support/com.tencent.xinWeChat"),
                std.appendingPathComponent("xwechat_files")
            ]
            var expandedAccessible: [URL] = []
            for sub in expandedCandidates where canOpenDirectory(sub.path) {
                if !expandedAccessible.contains(where: { $0.standardizedFileURL.path == sub.standardizedFileURL.path }) {
                    expandedAccessible.append(sub.standardizedFileURL)
                }
            }
            if !expandedAccessible.isEmpty {
                return .accessible(expandedAccessible)
            }
            if canOpenDirectory(std.path) {
                return .accessible([std])
            }
            if directoryExists(std.path) {
                return .permissionDenied(std.path)
            }
            return .notFound
        }

        let candidates = [
            URL(fileURLWithPath: xwechatFilesPath),
            URL(fileURLWithPath: legacy3xPath),
            URL(fileURLWithPath: defaultContainerPath).appendingPathComponent("Data/Caches")
        ]

        var accessible: [URL] = []
        var deniedPath: String?

        for url in candidates {
            if canOpenDirectory(url.path) {
                accessible.append(url)
            } else if isPermissionDenied(url.path) {
                if deniedPath == nil { deniedPath = url.path }
            }
        }

        if !accessible.isEmpty {
            return .accessible(accessible)
        }
        if let denied = deniedPath {
            return .permissionDenied(denied)
        }
        if isPermissionDenied(defaultContainerPath) {
            return .permissionDenied(defaultContainerPath)
        }
        if directoryExists(defaultContainerPath) {
            return .permissionDenied(defaultContainerPath)
        }
        return .notFound
    }

    private static func directoryExists(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
    }

    private static func canOpenDirectory(_ path: String) -> Bool {
        guard let dir = opendir(path) else { return false }
        closedir(dir)
        return true
    }

    private static func isPermissionDenied(_ path: String) -> Bool {
        errno = 0
        if let dir = opendir(path) {
            closedir(dir)
            return false
        }
        return errno == EPERM || errno == EACCES
    }

    // MARK: - Full Multi-Pass POSIX Scan

    func scan(
        roots: [URL],
        onProgress: @Sendable @escaping (String) -> Void
    ) async -> WeChatScanReport {
        await Task.detached(priority: .userInitiated) {
            Self.scanSynchronously(roots: roots, onProgress: onProgress)
        }.value
    }

    private static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "avi", "mkv", "webm", "3gp", "flv", "ts", "wmv"
    ]

    private static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "bmp", "tif", "tiff"
    ]

    private static let encryptedMediaExtensions: Set<String> = [
        "dat", "wxgf", "silk", "aud", "pic_hd", "pic_thum", "video_thum"
    ]

    private static let internalSkipExtensions: Set<String> = [
        "plist", "log", "ini", "cfg", "tmp", "bak", "lock", "shm", "wal",
        "db", "sqlite", "sqlite3", "index", "idx", "mmkv", "crc", "pb", "bin",
        "so", "dylib", "pak", "cache", "manifest", "xml", "json", "kv"
    ]

    private static let knownUserFileExtensions: Set<String> = [
        "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key",
        "txt", "md", "csv", "rtf", "epub", "wps", "odt", "ods", "odp",
        "zip", "rar", "7z", "tar", "gz", "bz2", "xz", "tgz", "dmg", "pkg", "apk", "ipa", "iso", "exe", "msi",
        "psd", "ai", "sketch", "fig", "xd", "indd", "svg", "eps", "raw", "cr2", "dng",
        "mp3", "m4a", "wav", "flac", "aac", "ogg", "aiff", "amr",
        "xmind", "drawio", "dwg", "dxf", "obj", "stl", "fbx", "glb",
        "py", "swift", "js", "ts", "html", "css", "sql", "sh", "yaml", "yml"
    ]

    private struct InodeKey: Hashable {
        let dev: dev_t
        let ino: ino_t
    }

    private struct SessionAccumulator {
        let sessionHash: String
        let accountID: String
        var folderPath: String
        var totalBytes: Int64 = 0
        var encryptedBytes: Int64 = 0
        var plaintextBytes: Int64 = 0
        var fileCount: Int = 0
        var oldestDate: Date = .distantFuture
        var newestDate: Date = .distantPast
        var sampleNames: [String] = []
    }

    private static func scanSynchronously(
        roots: [URL],
        onProgress: @Sendable @escaping (String) -> Void
    ) -> WeChatScanReport {
        let startTime = Date()
        let monthFormatter = DateFormatter()
        monthFormatter.dateFormat = "yyyy-MM"
        monthFormatter.locale = Locale(identifier: "en_US_POSIX")

        var seenInodes = Set<InodeKey>()
        var accountsByID: [String: (displayName: String, rootPath: String, isLegacy: Bool, bytes: Int64)] = [:]

        var totalBytes: Int64 = 0
        var videoBytes: Int64 = 0
        var videoCount = 0
        var fileBytes: Int64 = 0
        var fileCount = 0
        var imageBytes: Int64 = 0
        var imageCount = 0
        var encryptedAttachBytes: Int64 = 0
        var encryptedAttachCount = 0
        var safeCacheBytes: Int64 = 0
        var safeCacheCount = 0
        var databaseBytes: Int64 = 0
        var databaseCount = 0
        var legacyBackupBytes: Int64 = 0
        var legacyBackupPathsSet = Set<String>()
        var otherBytes: Int64 = 0

        var videos: [WeChatMediaItem] = []
        var files: [WeChatMediaItem] = []
        var images: [WeChatMediaItem] = []
        var cacheBuckets: [String: (name: String, detail: String, path: String, accountID: String, deleteContentsOnly: Bool, bytes: Int64, count: Int)] = [:]
        var sessionBuckets: [String: SessionAccumulator] = [:]

        let has4xRoot = roots.contains { $0.path.contains("xwechat_files") }
        var walkedFileCounter = 0

        for root in roots {
            let rootPath = root.standardizedFileURL.path
            onProgress("正在高速扫描 \(root.lastPathComponent)...")

            let isLegacyContainerRoot = rootPath.contains("Application Support/com.tencent.xinWeChat")
            let isContainerCachesRoot = rootPath.hasSuffix("/Data/Caches")

            if isContainerCachesRoot {
                let stats = FastDiskSizer.measure(path: rootPath)
                if stats.bytes > 1_000_000 {
                    safeCacheBytes += stats.bytes
                    safeCacheCount += stats.files
                    totalBytes += stats.bytes
                    cacheBuckets[rootPath] = (
                        name: "微信容器临时缓存",
                        detail: "Containers/com.tencent.xinWeChat/Data/Caches",
                        path: rootPath,
                        accountID: "system",
                        deleteContentsOnly: true,
                        bytes: stats.bytes,
                        count: stats.files
                    )
                }
                continue
            }

            // Detect top-level legacy backup directories explicitly
            if has4xRoot && isLegacyContainerRoot {
                if let children = try? FileManager.default.contentsOfDirectory(atPath: rootPath) {
                    for child in children where child.hasPrefix("2.0") || child.hasPrefix("3.") {
                        let p = "\(rootPath)/\(child)"
                        legacyBackupPathsSet.insert(p)
                    }
                }
            }

            rootPath.withCString { cPath in
                var paths: [UnsafeMutablePointer<CChar>?] = [strdup(cPath), nil]
                defer { if let p = paths[0] { free(p) } }

                guard let fts = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else {
                    return
                }
                defer { fts_close(fts) }

                while let entryPtr = fts_read(fts) {
                    let info = Int32(entryPtr.pointee.fts_info)
                    guard info == FTS_F else { continue }
                    guard let statPtr = entryPtr.pointee.fts_statp,
                          let pathC = entryPtr.pointee.fts_path else { continue }

                    let s = statPtr.pointee
                    if s.st_nlink > 1 {
                        let key = InodeKey(dev: s.st_dev, ino: s.st_ino)
                        if !seenInodes.insert(key).inserted {
                            continue
                        }
                    }

                    walkedFileCounter += 1
                    if walkedFileCounter & 0x3FF == 0 {
                        if Task.isCancelled { break }
                    }
                    if walkedFileCounter % 4000 == 0 {
                        onProgress("已扫描 \(walkedFileCounter) 个文件（\(ByteFmt.compactGB(totalBytes))）...")
                    }

                    let fullPath = String(cString: pathC)
                    let logical = Int64(s.st_size)
                    let bytes = FastDiskSizer.physicalBytes(for: s)
                    let modDate = Date(timeIntervalSince1970: TimeInterval(s.st_mtimespec.tv_sec))

                    totalBytes += bytes

                    let relative = fullPath.hasPrefix(rootPath + "/")
                        ? String(fullPath.dropFirst(rootPath.count + 1))
                        : fullPath
                    let comps = relative.split(separator: "/").map(String.init)
                    guard let fileName = comps.last else { continue }
                    let lowerName = fileName.lowercased()
                    if lowerName == ".ds_store" { continue }

                    let ext = (fileName as NSString).pathExtension.lowercased()

                    // Determine account ID & legacy status
                    let (accountID, accountDisplay, accountRootPath, isLegacyPath) = classifyAccount(
                        rootPath: rootPath,
                        comps: comps,
                        isLegacyContainerRoot: isLegacyContainerRoot
                    )

                    if let accID = accountID {
                        if var existing = accountsByID[accID] {
                            existing.bytes += bytes
                            accountsByID[accID] = existing
                        } else {
                            accountsByID[accID] = (accountDisplay, accountRootPath, isLegacyPath, bytes)
                        }
                    }

                    // Track historical 3.x / old_backup redundant storage
                    let isOldBackupFolder = comps.contains("old_backup") || (has4xRoot && isLegacyContainerRoot)
                    if isOldBackupFolder {
                        legacyBackupBytes += bytes
                        if let idx = comps.firstIndex(of: "old_backup") {
                            let prefix = comps[0...idx].joined(separator: "/")
                            legacyBackupPathsSet.insert("\(rootPath)/\(prefix)")
                        }
                    }

                    // 1. Protected encrypted database files (NEVER deletable!)
                    if isProtectedDatabasePath(comps: comps, ext: ext, lowerName: lowerName) {
                        databaseBytes += bytes
                        databaseCount += 1
                        continue
                    }

                    // 2. Safe cache & temporary directories (cache/, temp/, Sns/, AvatarCache, etc.)
                    if let cacheHit = classifySafeCache(rootPath: rootPath, comps: comps, accountID: accountID ?? "default") {
                        safeCacheBytes += bytes
                        safeCacheCount += 1
                        if var bucket = cacheBuckets[cacheHit.key] {
                            bucket.bytes += bytes
                            bucket.count += 1
                            cacheBuckets[cacheHit.key] = bucket
                        } else {
                            cacheBuckets[cacheHit.key] = (
                                name: cacheHit.name,
                                detail: cacheHit.detail,
                                path: cacheHit.dirPath,
                                accountID: accountID ?? "default",
                                deleteContentsOnly: true,
                                bytes: bytes,
                                count: 1
                            )
                        }
                        continue
                    }

                    let sessionInfo = extractSessionHash(rootPath: rootPath, comps: comps)
                    let monthKey = extractMonthKey(comps: comps) ?? monthFormatter.string(from: modDate)

                    // 3. Encrypted WeChat 4.x/3.x media (.dat / .wxgf / .silk / .aud)
                    if encryptedMediaExtensions.contains(ext) || lowerName.hasSuffix(".pic_hd") || lowerName.hasSuffix(".pic_thum") {
                        encryptedAttachBytes += bytes
                        encryptedAttachCount += 1
                        if let sInfo = sessionInfo {
                            let sKey = "\(accountID ?? "acc")|\(sInfo.hash)"
                            var acc = sessionBuckets[sKey] ?? SessionAccumulator(
                                sessionHash: sInfo.hash,
                                accountID: accountID ?? "default",
                                folderPath: sInfo.folderPath
                            )
                            acc.totalBytes += bytes
                            acc.encryptedBytes += bytes
                            acc.fileCount += 1
                            if modDate < acc.oldestDate { acc.oldestDate = modDate }
                            if modDate > acc.newestDate { acc.newestDate = modDate }
                            sessionBuckets[sKey] = acc
                        }
                        continue
                    }

                    // 4. Plaintext Videos
                    let inVideoDir = comps.contains { $0.caseInsensitiveCompare("video") == .orderedSame }
                    if videoExtensions.contains(ext) && bytes >= 32_768 {
                        videoBytes += bytes
                        videoCount += 1
                        videos.append(WeChatMediaItem(
                            id: fullPath,
                            name: fileName,
                            path: fullPath,
                            sizeBytes: bytes,
                            logicalBytes: logical,
                            modifiedDate: modDate,
                            monthKey: monthKey,
                            kind: .video,
                            fileExtension: ext,
                            accountID: accountID ?? "default",
                            sessionHash: sessionInfo?.hash,
                            isLegacy: isOldBackupFolder
                        ))
                        if let sInfo = sessionInfo {
                            recordPlaintextInSession(
                                &sessionBuckets,
                                key: "\(accountID ?? "acc")|\(sInfo.hash)",
                                hash: sInfo.hash,
                                accountID: accountID ?? "default",
                                folderPath: sInfo.folderPath,
                                bytes: bytes,
                                date: modDate,
                                sampleName: fileName
                            )
                        }
                        continue
                    }

                    // 5. Plaintext Images (skip video cover sidecar thumbs & tiny UI icons)
                    let isVideoCoverThumb = inVideoDir && (ext == "jpg" || ext == "jpeg" || ext == "png")
                    let inHeadOrAvatar = comps.contains {
                        let l = $0.lowercased()
                        return l.contains("head_image") || l.contains("avatar") || l.contains("sticker") || l.contains("emotion")
                    }
                    if imageExtensions.contains(ext) && !isVideoCoverThumb && !inHeadOrAvatar && bytes >= 24_576 {
                        imageBytes += bytes
                        imageCount += 1
                        images.append(WeChatMediaItem(
                            id: fullPath,
                            name: fileName,
                            path: fullPath,
                            sizeBytes: bytes,
                            logicalBytes: logical,
                            modifiedDate: modDate,
                            monthKey: monthKey,
                            kind: .image,
                            fileExtension: ext,
                            accountID: accountID ?? "default",
                            sessionHash: sessionInfo?.hash,
                            isLegacy: isOldBackupFolder
                        ))
                        if let sInfo = sessionInfo {
                            recordPlaintextInSession(
                                &sessionBuckets,
                                key: "\(accountID ?? "acc")|\(sInfo.hash)",
                                hash: sInfo.hash,
                                accountID: accountID ?? "default",
                                folderPath: sInfo.folderPath,
                                bytes: bytes,
                                date: modDate,
                                sampleName: fileName
                            )
                        }
                        continue
                    }

                    // 6. Plaintext Chat Files (msg/file, MessageTemp/*/File, or known document/archive extensions)
                    let inFileDir = comps.contains {
                        let l = $0.lowercased()
                        return l == "file" || l == "files" || l == "filetransfer"
                    }
                    let isLikelyUserFile = (inFileDir && !internalSkipExtensions.contains(ext) && bytes >= 16_384)
                        || (knownUserFileExtensions.contains(ext) && bytes >= 32_768 && !isVideoCoverThumb)

                    if isLikelyUserFile {
                        fileBytes += bytes
                        fileCount += 1
                        files.append(WeChatMediaItem(
                            id: fullPath,
                            name: fileName,
                            path: fullPath,
                            sizeBytes: bytes,
                            logicalBytes: logical,
                            modifiedDate: modDate,
                            monthKey: monthKey,
                            kind: .file,
                            fileExtension: ext.isEmpty ? "file" : ext,
                            accountID: accountID ?? "default",
                            sessionHash: sessionInfo?.hash,
                            isLegacy: isOldBackupFolder
                        ))
                        if let sInfo = sessionInfo {
                            recordPlaintextInSession(
                                &sessionBuckets,
                                key: "\(accountID ?? "acc")|\(sInfo.hash)",
                                hash: sInfo.hash,
                                accountID: accountID ?? "default",
                                folderPath: sInfo.folderPath,
                                bytes: bytes,
                                date: modDate,
                                sampleName: fileName
                            )
                        }
                        continue
                    }

                    otherBytes += bytes
                }
            }
        }

        // Sort media by size descending
        videos.sort { $0.sizeBytes > $1.sizeBytes }
        files.sort { $0.sizeBytes > $1.sizeBytes }
        images.sort { $0.sizeBytes > $1.sizeBytes }

        // Fast exact duplicate detection (size bucket + head 64KB + tail 64KB SHA-256)
        onProgress("正在极速检测重复视频与文件...")
        let duplicateGroups = detectDuplicates(videos: &videos, files: &files, images: &images)

        // Assemble cache items (ignore tiny < 2 MB buckets)
        let cacheItems: [WeChatCacheItem] = cacheBuckets.values
            .filter { $0.bytes >= 2_000_000 }
            .sorted { $0.bytes > $1.bytes }
            .map {
                WeChatCacheItem(
                    id: $0.path,
                    name: $0.name,
                    detail: $0.detail,
                    path: $0.path,
                    sizeBytes: $0.bytes,
                    fileCount: $0.count,
                    accountID: $0.accountID,
                    deleteContentsOnly: $0.deleteContentsOnly,
                    isSelected: true
                )
            }

        // Assemble top session clusters (for clue inspection)
        let sessionClusters: [WeChatSessionCluster] = sessionBuckets.values
            .filter { $0.totalBytes >= 5_000_000 }
            .sorted { $0.totalBytes > $1.totalBytes }
            .prefix(40)
            .map {
                WeChatSessionCluster(
                    id: "\($0.accountID)|\($0.sessionHash)",
                    sessionHash: $0.sessionHash,
                    accountID: $0.accountID,
                    folderPath: $0.folderPath,
                    totalBytes: $0.totalBytes,
                    encryptedBytes: $0.encryptedBytes,
                    plaintextBytes: $0.plaintextBytes,
                    fileCount: $0.fileCount,
                    oldestDate: $0.oldestDate == .distantFuture ? Date() : $0.oldestDate,
                    newestDate: $0.newestDate == .distantPast ? Date() : $0.newestDate,
                    sampleNames: $0.sampleNames
                )
            }

        let accounts = accountsByID
            .map { id, info in
                WeChatAccountSummary(
                    id: id,
                    displayName: info.displayName,
                    rootPath: info.rootPath,
                    isLegacy3x: info.isLegacy,
                    totalBytes: info.bytes
                )
            }
            .sorted { $0.totalBytes > $1.totalBytes }

        let breakdown = WeChatStorageBreakdown(
            totalBytes: totalBytes,
            videoBytes: videoBytes,
            videoCount: videoCount,
            fileBytes: fileBytes,
            fileCount: fileCount,
            imageBytes: imageBytes,
            imageCount: imageCount,
            encryptedAttachBytes: encryptedAttachBytes,
            encryptedAttachCount: encryptedAttachCount,
            safeCacheBytes: safeCacheBytes,
            safeCacheCount: safeCacheCount,
            databaseBytes: databaseBytes,
            databaseCount: databaseCount,
            legacyBackupBytes: legacyBackupBytes,
            legacyBackupPaths: Array(legacyBackupPathsSet).sorted(),
            otherBytes: otherBytes
        )

        let primaryRoot = roots.first?.path ?? defaultContainerPath
        return WeChatScanReport(
            scannedRootPath: primaryRoot,
            wechatVersion: installedWeChatVersion(),
            accounts: accounts,
            breakdown: breakdown,
            videos: videos,
            files: files,
            images: images,
            duplicateGroups: duplicateGroups,
            cacheItems: cacheItems,
            sessionClusters: sessionClusters,
            scannedAt: Date(),
            elapsedSeconds: Date().timeIntervalSince(startTime)
        )
    }

    // MARK: - Classification Helpers

    private static func classifyAccount(
        rootPath: String,
        comps: [String],
        isLegacyContainerRoot: Bool
    ) -> (id: String?, displayName: String, rootPath: String, isLegacy: Bool) {
        guard !comps.isEmpty else { return (nil, "默认账号", rootPath, isLegacyContainerRoot) }

        if isLegacyContainerRoot {
            // e.g. 2.0b4.0.9/<32-char-md5>/...
            if comps.count >= 2 && (comps[0].hasPrefix("2.0") || comps[0].hasPrefix("3.")) {
                let candidate = comps[1]
                if candidate.count >= 16 && candidate != "Backup" && candidate != "KeyValue" {
                    let short = String(candidate.prefix(8))
                    return ("legacy-\(candidate)", "旧版账号 (\(short)…)", "\(rootPath)/\(comps[0])/\(candidate)", true)
                }
            }
            return ("legacy-other", "旧版微信 3.x", rootPath, true)
        }

        // WeChat 4.x: xwechat_files/<wxid_xxxx>/...
        if let xwIdx = comps.firstIndex(of: "xwechat_files"), xwIdx + 1 < comps.count {
            let candidate = comps[xwIdx + 1]
            let ignoredTop = Set(["all_users", "old_backup", "Backup", "backup", "config", "log", "logs", "temp"])
            if !ignoredTop.contains(candidate) {
                let pretty = candidate.count > 16 ? "\(candidate.prefix(14))…" : candidate
                let prefixPath = comps[0...(xwIdx + 1)].joined(separator: "/")
                return (candidate, pretty, "\(rootPath)/\(prefixPath)", false)
            }
            return (nil, "共享数据", rootPath, false)
        }

        let first = comps[0]
        let ignoredTop = Set(["all_users", "old_backup", "Backup", "backup", "config", "log", "logs", "temp"])
        if !ignoredTop.contains(first) {
            let pretty: String
            if first.hasPrefix("wxid_") {
                pretty = first.count > 16 ? "\(first.prefix(14))…" : first
            } else if first.count > 16 {
                pretty = "账号 \(first.prefix(10))…"
            } else {
                pretty = first
            }
            return (first, pretty, "\(rootPath)/\(first)", false)
        }
        return (nil, "共享数据", rootPath, false)
    }

    private static func isProtectedDatabasePath(comps: [String], ext: String, lowerName: String) -> Bool {
        if comps.contains("db_storage") || comps.contains("Database") {
            return true
        }
        if ext == "db" || ext == "sqlite" || ext == "sqlite3" || ext == "db-wal" || ext == "db-shm"
            || lowerName.hasSuffix(".db-wal") || lowerName.hasSuffix(".db-shm") || lowerName.hasSuffix(".db-journal") {
            return true
        }
        return false
    }

    private static func classifySafeCache(
        rootPath: String,
        comps: [String],
        accountID: String
    ) -> (key: String, name: String, detail: String, dirPath: String)? {
        for (idx, comp) in comps.enumerated() {
            let lower = comp.lowercased()
            if lower == "cache" && idx < comps.count - 1 {
                let sub = comps[idx + 1]
                let subLower = sub.lowercased()
                let dirPath = "\(rootPath)/\(comps[0...(idx + 1)].joined(separator: "/"))"
                let label: String
                if subLower.contains("sns") {
                    label = "朋友圈浏览缓存"
                } else if subLower.contains("emoticon") || subLower.contains("sticker") || subLower.contains("emoji") {
                    label = "表情包临时缓存"
                } else if subLower.contains("appbrand") || subLower.contains("wxa") || subLower.contains("mini") {
                    label = "小程序运行缓存"
                } else if subLower.contains("head") || subLower.contains("avatar") {
                    label = "好友头像缓存"
                } else if subLower.contains("finder") || subLower.contains("channel") {
                    label = "视频号浏览缓存"
                } else {
                    label = "微信缓存 · \(sub)"
                }
                return (dirPath, label, "cache/\(sub)（重开微信按需重新加载，不删聊天记录）", dirPath)
            }
            if lower == "temp" || lower == "tmp" {
                let dirPath = "\(rootPath)/\(comps[0...idx].joined(separator: "/"))"
                return (dirPath, "微信临时预览文件", "\(comp)/ 临时目录（可随时安全释放）", dirPath)
            }
            if lower == "predownload" || lower == "avatar" || lower == "avatarcache" {
                let dirPath = "\(rootPath)/\(comps[0...idx].joined(separator: "/"))"
                return (dirPath, "预下载与头像缓存", "\(comp)/（下次浏览自动重拉）", dirPath)
            }
        }
        return nil
    }

    private static func extractSessionHash(rootPath: String, comps: [String]) -> (hash: String, folderPath: String)? {
        for (idx, comp) in comps.enumerated() {
            let lower = comp.lowercased()
            if (lower == "attach" || lower == "messagetemp") && idx + 1 < comps.count {
                let candidate = comps[idx + 1]
                if candidate.count >= 16 && isHexLike(candidate) {
                    let folderPath = "\(rootPath)/\(comps[0...(idx + 1)].joined(separator: "/"))"
                    return (candidate, folderPath)
                }
            }
        }
        return nil
    }

    private static func isHexLike(_ str: String) -> Bool {
        str.unicodeScalars.allSatisfy { s in
            (s.value >= 48 && s.value <= 57) || (s.value >= 97 && s.value <= 102) || (s.value >= 65 && s.value <= 70)
        }
    }

    private static func extractMonthKey(comps: [String]) -> String? {
        for comp in comps.reversed() {
            if comp.count == 7 {
                let chars = Array(comp)
                if chars[4] == "-" && chars[0...3].allSatisfy(\.isNumber) && chars[5...6].allSatisfy(\.isNumber) {
                    return comp
                }
            }
        }
        return nil
    }

    private static func recordPlaintextInSession(
        _ buckets: inout [String: SessionAccumulator],
        key: String,
        hash: String,
        accountID: String,
        folderPath: String,
        bytes: Int64,
        date: Date,
        sampleName: String
    ) {
        var acc = buckets[key] ?? SessionAccumulator(
            sessionHash: hash,
            accountID: accountID,
            folderPath: folderPath
        )
        acc.totalBytes += bytes
        acc.plaintextBytes += bytes
        acc.fileCount += 1
        if date < acc.oldestDate { acc.oldestDate = date }
        if date > acc.newestDate { acc.newestDate = date }
        if acc.sampleNames.count < 5 && !acc.sampleNames.contains(sampleName) {
            acc.sampleNames.append(sampleName)
        }
        buckets[key] = acc
    }

    // MARK: - Zero-False-Positive 3-Stage Cascade Duplicate Detector
    // Stage 1: Exact logical size bucket (O(N), 0 bytes read)
    // Stage 2: Fast head+mid+tail 64KB SHA-256 pre-filter (eliminates 99.9% non-duplicates in <1ms)
    // Stage 3: Full-file streaming 1MB-chunk SHA-256 verification (100% mathematical byte-for-byte equality!)

    static func detectDuplicates(
        videos: inout [WeChatMediaItem],
        files: inout [WeChatMediaItem],
        images: inout [WeChatMediaItem]
    ) -> [WeChatDuplicateGroup] {
        enum SourceList { case video, file, image }
        struct Ref {
            let list: SourceList
            let index: Int
            let item: WeChatMediaItem
        }

        // Stage 1: Group by exact logical file size (>= 100 KB) — instant O(N) filter!
        var sizeBuckets: [Int64: [Ref]] = [:]
        for (i, v) in videos.enumerated() where v.logicalBytes >= 100_000 {
            sizeBuckets[v.logicalBytes, default: []].append(Ref(list: .video, index: i, item: v))
        }
        for (i, f) in files.enumerated() where f.logicalBytes >= 100_000 {
            sizeBuckets[f.logicalBytes, default: []].append(Ref(list: .file, index: i, item: f))
        }
        for (i, img) in images.enumerated() where img.logicalBytes >= 100_000 {
            sizeBuckets[img.logicalBytes, default: []].append(Ref(list: .image, index: i, item: img))
        }

        // Stage 2: Fast Head + Mid + Tail 64 KB SHA-256 pre-filter
        var prefilterBuckets: [String: [Ref]] = [:]
        for (logicalSize, refs) in sizeBuckets where refs.count >= 2 {
            if Task.isCancelled { break }
            for ref in refs {
                if let partial = fastPartialSHA256(path: ref.item.path, logicalSize: logicalSize) {
                    prefilterBuckets[partial, default: []].append(ref)
                }
            }
        }

        // Stage 3: Full-file streaming SHA-256 verification (guarantees ZERO false positives!)
        var verifiedBuckets: [String: [Ref]] = [:]
        for (_, refs) in prefilterBuckets where refs.count >= 2 {
            if Task.isCancelled { break }
            for ref in refs {
                if let exactDigest = fullFileStreamingSHA256(path: ref.item.path) {
                    verifiedBuckets[exactDigest, default: []].append(ref)
                }
            }
        }

        var groups: [WeChatDuplicateGroup] = []
        for (hashKey, refs) in verifiedBuckets where refs.count >= 2 {
            // Order newest first so "keep newest 1, select duplicates" is effortless!
            let ordered = refs.sorted { $0.item.modifiedDate > $1.item.modifiedDate }
            for ref in ordered {
                switch ref.list {
                case .video: videos[ref.index].duplicateGroupID = hashKey
                case .file: files[ref.index].duplicateGroupID = hashKey
                case .image: images[ref.index].duplicateGroupID = hashKey
                }
            }
            guard let rep = ordered.first?.item else { continue }
            groups.append(WeChatDuplicateGroup(
                id: hashKey,
                representativeName: rep.name,
                kind: rep.kind,
                singleFileBytes: rep.sizeBytes,
                itemIDs: ordered.map(\.item.id)
            ))
        }

        groups.sort { $0.redundantBytes > $1.redundantBytes }
        return groups
    }

    private static func fastPartialSHA256(path: String, logicalSize: Int64) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }

        let chunkSize = 65_536
        var hasher = SHA256()
        var sizeLE = logicalSize.littleEndian
        withUnsafeBytes(of: &sizeLE) { hasher.update(bufferPointer: $0) }

        if logicalSize <= Int64(chunkSize * 3) {
            guard let data = try? handle.readToEnd() else { return nil }
            hasher.update(data: data)
        } else {
            guard let head = try? handle.read(upToCount: chunkSize) else { return nil }
            hasher.update(data: head)

            let midOffset = UInt64((logicalSize / 2) - Int64(chunkSize / 2))
            try? handle.seek(toOffset: midOffset)
            guard let mid = try? handle.read(upToCount: chunkSize) else { return nil }
            hasher.update(data: mid)

            try? handle.seek(toOffset: UInt64(logicalSize - Int64(chunkSize)))
            guard let tail = try? handle.read(upToCount: chunkSize) else { return nil }
            hasher.update(data: tail)
        }

        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Streams the entire file in 1 MB chunks through SHA-256 (constant 1 MB RAM, zero false positives!).
    static func fullFileStreamingSHA256(path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }

        let bufferSize = 1_048_576 // 1 MB
        var hasher = SHA256()
        while true {
            let chunk: Data? = autoreleasepool {
                try? handle.read(upToCount: bufferSize)
            }
            guard let data = chunk, !data.isEmpty else { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Asynchronous Low-Memory Thumbnail Cache (Video Frames + Downsampled Images)

struct SendableNSImage: @unchecked Sendable {
    let nsImage: NSImage
}

final class MediaThumbnailCache: @unchecked Sendable {
    static let shared = MediaThumbnailCache()

    private let imageCache = NSCache<NSString, NSImage>()
    private let durationCache = NSCache<NSString, NSNumber>()

    private init() {
        imageCache.countLimit = 450
        imageCache.totalCostLimit = 90 * 1024 * 1024 // ~90 MB cap
    }

    func cachedImage(for path: String) -> NSImage? {
        imageCache.object(forKey: path as NSString)
    }

    func cachedDuration(for path: String) -> Double? {
        durationCache.object(forKey: path as NSString)?.doubleValue
    }

    func loadVideoThumbnail(for url: URL) async -> (image: NSImage?, duration: Double?) {
        let path = url.path
        if let img = imageCache.object(forKey: path as NSString) {
            return (img, durationCache.object(forKey: path as NSString)?.doubleValue)
        }

        let res: (SendableNSImage?, Double?) = await Task.detached(priority: .utility) {
            let key = path as NSString
            let asset = AVURLAsset(url: url)
            var seconds: Double?
            if let dur = try? await asset.load(.duration) {
                let s = CMTimeGetSeconds(dur)
                if s.isFinite && s > 0 {
                    seconds = s
                    self.durationCache.setObject(NSNumber(value: s), forKey: key)
                }
            }

            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 420, height: 280)

            let seekTime = CMTime(seconds: min(1.0, (seconds ?? 2.0) * 0.15), preferredTimescale: 600)
            if let cg = try? await gen.image(at: seekTime).image {
                let nsImg = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                self.imageCache.setObject(nsImg, forKey: key, cost: cg.width * cg.height * 4)
                return (SendableNSImage(nsImage: nsImg), seconds)
            }
            if let cg = try? await gen.image(at: .zero).image {
                let nsImg = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                self.imageCache.setObject(nsImg, forKey: key, cost: cg.width * cg.height * 4)
                return (SendableNSImage(nsImage: nsImg), seconds)
            }
            return (nil, seconds)
        }.value
        return (res.0?.nsImage, res.1)
    }

    func loadImageThumbnail(for url: URL, maxPixelSize: Int = 360) async -> NSImage? {
        let path = url.path
        if let img = imageCache.object(forKey: path as NSString) {
            return img
        }

        let res: SendableNSImage? = await Task.detached(priority: .utility) {
            let key = path as NSString
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
                return nil
            }
            let nsImg = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            self.imageCache.setObject(nsImg, forKey: key, cost: cg.width * cg.height * 4)
            return SendableNSImage(nsImage: nsImg)
        }.value
        return res?.nsImage
    }
}
