import Foundation

public struct RimeWorkspaceSnapshot: Sendable {
    public var installation: RimeInstallationInfo
    public var systemColorSchemes: [SquirrelColorScheme]
    public var systemAppOptions: [SquirrelAppOption]
    public var squirrelCustom: SquirrelCustomConfig
    public var defaultCustom: RimeDefaultConfig
    public var schemas: [RimeSchemaInfo]
    public var backups: [RimeBackupSnapshot]
    public var hasExistingSquirrelCustom: Bool
    public var hasExistingDefaultCustom: Bool
    public var userDirSizeBytes: Int64
    public var userFileCount: Int

    public init(
        installation: RimeInstallationInfo,
        systemColorSchemes: [SquirrelColorScheme],
        systemAppOptions: [SquirrelAppOption],
        squirrelCustom: SquirrelCustomConfig,
        defaultCustom: RimeDefaultConfig,
        schemas: [RimeSchemaInfo],
        backups: [RimeBackupSnapshot],
        hasExistingSquirrelCustom: Bool,
        hasExistingDefaultCustom: Bool,
        userDirSizeBytes: Int64,
        userFileCount: Int
    ) {
        self.installation = installation
        self.systemColorSchemes = systemColorSchemes
        self.systemAppOptions = systemAppOptions
        self.squirrelCustom = squirrelCustom
        self.defaultCustom = defaultCustom
        self.schemas = schemas
        self.backups = backups
        self.hasExistingSquirrelCustom = hasExistingSquirrelCustom
        self.hasExistingDefaultCustom = hasExistingDefaultCustom
        self.userDirSizeBytes = userDirSizeBytes
        self.userFileCount = userFileCount
    }
}

/// Pure file-system manager for `~/Library/Rime`, Squirrel's `SharedSupport`, and atomic backup snapshots.
public final class RimeWorkspaceManager: @unchecked Sendable {
    public let userDir: URL
    public let squirrelAppURL: URL
    public let backupRootDir: URL

    public var sharedSupportDir: URL {
        squirrelAppURL.appendingPathComponent("Contents/SharedSupport", isDirectory: true)
    }

    public var squirrelExecutableURL: URL {
        squirrelAppURL.appendingPathComponent("Contents/MacOS/Squirrel")
    }

    public var squirrelCustomURL: URL {
        userDir.appendingPathComponent("squirrel.custom.yaml")
    }

    public var defaultCustomURL: URL {
        userDir.appendingPathComponent("default.custom.yaml")
    }

    public var installationYAMLURL: URL {
        userDir.appendingPathComponent("installation.yaml")
    }

    public init(
        userDir: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Rime", isDirectory: true),
        squirrelAppURL: URL? = nil,
        backupRootDir: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/RimeStudio/Backups", isDirectory: true)
    ) {
        self.userDir = userDir
        self.backupRootDir = backupRootDir

        if let explicit = squirrelAppURL {
            self.squirrelAppURL = explicit
        } else {
            let systemPath = URL(fileURLWithPath: "/Library/Input Methods/Squirrel.app", isDirectory: true)
            let userPath = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Input Methods/Squirrel.app", isDirectory: true)
            if FileManager.default.fileExists(atPath: systemPath.path) {
                self.squirrelAppURL = systemPath
            } else {
                self.squirrelAppURL = userPath
            }
        }
    }

    public func loadWorkspace() -> RimeWorkspaceSnapshot {
        let fm = FileManager.default

        var installation = RimeInstallationInfo()
        installation.isSquirrelInstalled = fm.fileExists(atPath: squirrelAppURL.path)
        installation.squirrelAppPath = squirrelAppURL.path
        installation.userDirPath = userDir.path

        if let instText = try? String(contentsOf: installationYAMLURL, encoding: .utf8) {
            installation = RimeYAMLCodec.parseInstallationYAML(instText, base: installation)
        }
        // Always cross-check Squirrel.app/Contents/Info.plist (Squirrel stores version in CFBundleVersion
        // and updates it immediately upon .pkg installation even before installation.yaml is regenerated).
        if let plist = NSDictionary(contentsOf: squirrelAppURL.appendingPathComponent("Contents/Info.plist")) {
            let shortVer = (plist["CFBundleShortVersionString"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let bundleVer = (plist["CFBundleVersion"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let plistVer = !shortVer.isEmpty ? shortVer : bundleVer
            if !plistVer.isEmpty {
                installation.distributionVersion = plistVer
            }
        }

        // 1. Parse Squirrel SharedSupport defaults & presets
        var sysSchemes: [SquirrelColorScheme] = []
        var sysApps: [SquirrelAppOption] = []
        var baseStyle = SquirrelStyleConfig()
        let sysSquirrelURL = sharedSupportDir.appendingPathComponent("squirrel.yaml")
        if let sysText = try? String(contentsOf: sysSquirrelURL, encoding: .utf8) {
            let parsed = RimeYAMLCodec.parseSystemSquirrelYAML(sysText)
            sysSchemes = parsed.schemes
            sysApps = parsed.appOptions
            baseStyle = parsed.baseStyle
        }

        // 2. Parse user `squirrel.custom.yaml` (or use clean recommended starter defaults)
        let hasSquirrelCustom = fm.fileExists(atPath: squirrelCustomURL.path)
        let squirrelCustom: SquirrelCustomConfig
        if hasSquirrelCustom, let text = try? String(contentsOf: squirrelCustomURL, encoding: .utf8) {
            squirrelCustom = RimeYAMLCodec.parseSquirrelCustomYAML(text, fallbackStyle: baseStyle)
        } else {
            var starter = SquirrelCustomConfig()
            starter.style = baseStyle
            squirrelCustom = starter
        }

        // 3. Parse user `default.custom.yaml` (or infer from SharedSupport default.yaml)
        let hasDefaultCustom = fm.fileExists(atPath: defaultCustomURL.path)
        var defaultCustom: RimeDefaultConfig
        if hasDefaultCustom, let text = try? String(contentsOf: defaultCustomURL, encoding: .utf8) {
            defaultCustom = RimeYAMLCodec.parseDefaultCustomYAML(text)
        } else {
            defaultCustom = RimeDefaultConfig()
            let sysDefaultURL = sharedSupportDir.appendingPathComponent("default.yaml")
            if let sysDefText = try? String(contentsOf: sysDefaultURL, encoding: .utf8) {
                let parsedDef = RimeYAMLCodec.parseDefaultCustomYAML(sysDefText)
                defaultCustom.pageSize = parsedDef.pageSize
                defaultCustom.switcherHotkeys = parsedDef.switcherHotkeys
                defaultCustom.asciiComposer = parsedDef.asciiComposer
                defaultCustom.enabledSchemas = parsedDef.enabledSchemas
            }
        }

        // 4. Discover installed schemas from user dir + SharedSupport
        let schemas = discoverSchemas()

        // 5. Compute user directory stats
        let (sizeBytes, fileCount) = directoryStats(at: userDir)

        // 6. List backups
        let backups = listBackups()

        return RimeWorkspaceSnapshot(
            installation: installation,
            systemColorSchemes: sysSchemes,
            systemAppOptions: sysApps,
            squirrelCustom: squirrelCustom,
            defaultCustom: defaultCustom,
            schemas: schemas,
            backups: backups,
            hasExistingSquirrelCustom: hasSquirrelCustom,
            hasExistingDefaultCustom: hasDefaultCustom,
            userDirSizeBytes: sizeBytes,
            userFileCount: fileCount
        )
    }

    public func discoverSchemas() -> [RimeSchemaInfo] {
        var byID: [String: RimeSchemaInfo] = [:]
        // Scan SharedSupport first, then userDir so user schemas override system schemas cleanly
        scanSchemas(in: sharedSupportDir, source: .sharedSupport, into: &byID)
        scanSchemas(in: userDir, source: .userDirectory, into: &byID)

        return byID.values.sorted { lhs, rhs in
            if lhs.source != rhs.source {
                return lhs.source == .userDirectory
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private func scanSchemas(in dir: URL, source: RimeSchemaInfo.SchemaSource, into map: inout [String: RimeSchemaInfo]) {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return }

        for url in entries where url.lastPathComponent.hasSuffix(".schema.yaml") {
            guard let text = try? String(contentsOf: url, encoding: .utf8),
                  let info = RimeYAMLCodec.parseSchemaMetadata(text, source: source, filePath: url.path) else {
                continue
            }
            map[info.schemaID] = info
        }
    }

    /// Creates a timestamped backup snapshot of existing custom YAML files before modifying them.
    @discardableResult
    public func createBackup(reason: String) throws -> RimeBackupSnapshot? {
        let fm = FileManager.default
        let targets = ["squirrel.custom.yaml", "default.custom.yaml", "installation.yaml"]
        let existing = targets.filter { fm.fileExists(atPath: userDir.appendingPathComponent($0).path) }
        guard !existing.isEmpty else { return nil }

        try fm.createDirectory(at: backupRootDir, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let stamp = formatter.string(from: Date())
        let snapDir = backupRootDir.appendingPathComponent("backup-\(stamp)", isDirectory: true)
        try fm.createDirectory(at: snapDir, withIntermediateDirectories: true)

        for name in existing {
            let src = userDir.appendingPathComponent(name)
            let dst = snapDir.appendingPathComponent(name)
            try fm.copyItem(at: src, to: dst)
        }

        let meta: [String: String] = [
            "reason": reason,
            "created_at": ISO8601DateFormatter().string(from: Date())
        ]
        if let metaData = try? JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted]) {
            try? metaData.write(to: snapDir.appendingPathComponent("meta.json"), options: .atomic)
        }

        pruneOldBackups(keepLatest: 30)

        return RimeBackupSnapshot(
            directoryURL: snapDir,
            createdAt: Date(),
            reason: reason,
            files: existing
        )
    }

    public func listBackups() -> [RimeBackupSnapshot] {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(
            at: backupRootDir,
            includingPropertiesForKeys: [.creationDateKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        let iso = ISO8601DateFormatter()
        var result: [RimeBackupSnapshot] = []
        for dir in dirs where dir.lastPathComponent.hasPrefix("backup-") {
            let files = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? [])
                .filter { $0.hasSuffix(".yaml") }
                .sorted()
            guard !files.isEmpty else { continue }

            var reason = "配置快照"
            var date = (try? dir.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date.distantPast
            let metaURL = dir.appendingPathComponent("meta.json")
            if let data = try? Data(contentsOf: metaURL),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
                if let r = obj["reason"], !r.isEmpty { reason = r }
                if let ts = obj["created_at"], let parsed = iso.date(from: ts) { date = parsed }
            }
            result.append(RimeBackupSnapshot(directoryURL: dir, createdAt: date, reason: reason, files: files))
        }
        return result.sorted { $0.createdAt > $1.createdAt }
    }

    /// Restores YAML files from a snapshot back into `~/Library/Rime` (taking a safety backup first).
    public func restoreBackup(_ snapshot: RimeBackupSnapshot) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: userDir, withIntermediateDirectories: true)
        _ = try? createBackup(reason: "回滚前自动保护")

        for name in snapshot.files {
            let src = snapshot.directoryURL.appendingPathComponent(name)
            let dst = userDir.appendingPathComponent(name)
            guard fm.fileExists(atPath: src.path) else { continue }
            let data = try Data(contentsOf: src)
            try data.write(to: dst, options: .atomic)
        }
    }

    /// Atomically writes `squirrel.custom.yaml`, `default.custom.yaml`, and optionally updated `sync_dir`.
    public func saveConfigurations(
        squirrelCustom: SquirrelCustomConfig,
        defaultCustom: RimeDefaultConfig,
        allAvailableSchemes: [SquirrelColorScheme],
        syncDirOverride: String?,
        backupReason: String = "保存配置并部署"
    ) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: userDir, withIntermediateDirectories: true)
        _ = try? createBackup(reason: backupReason)

        let squirrelYAML = RimeYAMLCodec.serializeSquirrelCustom(squirrelCustom, allAvailableSchemes: allAvailableSchemes)
        try Data(squirrelYAML.utf8).write(to: squirrelCustomURL, options: .atomic)

        let defaultYAML = RimeYAMLCodec.serializeDefaultCustom(defaultCustom)
        try Data(defaultYAML.utf8).write(to: defaultCustomURL, options: .atomic)

        if let syncDir = syncDirOverride, !syncDir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let existingInst = (try? String(contentsOf: installationYAMLURL, encoding: .utf8)) ?? ""
            let updatedInst = RimeYAMLCodec.updateSyncDir(in: existingInst, newSyncDir: syncDir)
            try Data(updatedInst.utf8).write(to: installationYAMLURL, options: .atomic)
        }
    }

    public func readRawFile(named fileName: String) -> String? {
        try? String(contentsOf: userDir.appendingPathComponent(fileName), encoding: .utf8)
    }

    private func pruneOldBackups(keepLatest: Int) {
        let all = listBackups()
        guard all.count > keepLatest else { return }
        for stale in all.dropFirst(keepLatest) {
            try? FileManager.default.removeItem(at: stale.directoryURL)
        }
    }

    private func directoryStats(at dir: URL) -> (Int64, Int) {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return (0, 0) }

        var totalBytes: Int64 = 0
        var count = 0
        for case let url as URL in enumerator {
            guard let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  vals.isRegularFile == true else { continue }
            totalBytes += Int64(vals.fileSize ?? 0)
            count += 1
        }
        return (totalBytes, count)
    }
}
