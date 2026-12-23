import Foundation

public final class ProfileStore: @unchecked Sendable {
    public let supportDir: URL
    public let coreHomeDir: URL
    private let profilesURL: URL
    private let settingsURL: URL
    private let selectedPoliciesURL: URL
    private let localOverridesURL: URL
    private let lock = NSLock()
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()
    private let decoder = JSONDecoder()

    public init(baseDir: URL? = nil) {
        let appSupport = baseDir ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.supportDir = appSupport.appendingPathComponent("IcedAmericano", isDirectory: true)
        self.coreHomeDir = supportDir.appendingPathComponent("core", isDirectory: true)
        self.profilesURL = supportDir.appendingPathComponent("profiles.json")
        self.settingsURL = supportDir.appendingPathComponent("settings.json")
        self.selectedPoliciesURL = supportDir.appendingPathComponent("selected_policies.json")
        self.localOverridesURL = supportDir.appendingPathComponent("local_overrides.json")
        let fm = FileManager.default
        try? fm.createDirectory(at: supportDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.createDirectory(at: coreHomeDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: supportDir.path)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: coreHomeDir.path)
    }

    private func writePrivateFile(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public func ensureGeoAssets(bundleResourceURL: URL?) {
        lock.lock()
        defer { lock.unlock() }
        let dst = coreHomeDir.appendingPathComponent("geoip.metadb")
        if FileManager.default.fileExists(atPath: dst.path),
           let attr = try? FileManager.default.attributesOfItem(atPath: dst.path),
           let size = attr[.size] as? Int64, size > 100_000 {
            return
        }
        guard let resURL = bundleResourceURL else { return }
        let src = resURL.appendingPathComponent("geoip.metadb")
        if FileManager.default.fileExists(atPath: src.path) {
            try? FileManager.default.removeItem(at: dst)
            try? FileManager.default.copyItem(at: src, to: dst)
        }
    }

    public func loadSettings() -> AppSettings {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: settingsURL),
              let decoded = try? decoder.decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return decoded
    }

    public func saveSettings(_ settings: AppSettings) {
        lock.lock()
        defer { lock.unlock() }
        if let data = try? encoder.encode(settings) {
            try? writePrivateFile(data, to: settingsURL)
        }
    }

    public func loadLocalOverrides() -> LocalOverrideConfig {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: localOverridesURL),
              let decoded = try? decoder.decode(LocalOverrideConfig.self, from: data) else {
            return LocalOverrideConfig()
        }
        return decoded
    }

    public func saveLocalOverrides(_ overrides: LocalOverrideConfig) {
        lock.lock()
        defer { lock.unlock() }
        if let data = try? encoder.encode(overrides) {
            try? writePrivateFile(data, to: localOverridesURL)
        }
    }

    public func loadProfiles() -> [ConfigProfile] {
        lock.lock()
        defer { lock.unlock() }
        if let data = try? Data(contentsOf: profilesURL) {
            if let decoded = try? decoder.decode([ConfigProfile].self, from: data), !decoded.isEmpty {
                return decoded
            }
            // Preserve unreadable/corrupt user profiles instead of silently overwriting!
            let ts = Int(Date().timeIntervalSince1970)
            let backupURL = supportDir.appendingPathComponent("profiles.json.corrupt.\(ts)")
            try? FileManager.default.moveItem(at: profilesURL, to: backupURL)
        }
        let def = buildProfile(id: "default-profile", name: "Default.conf", rawContent: ConfigParser.defaultConf, sourceUrl: nil)
        if let data = try? encoder.encode([def]) {
            try? writePrivateFile(data, to: profilesURL)
        }
        return [def]
    }

    public func saveProfiles(_ profiles: [ConfigProfile]) {
        lock.lock()
        defer { lock.unlock() }
        if let data = try? encoder.encode(profiles) {
            try? writePrivateFile(data, to: profilesURL)
        }
    }

    // MARK: - Per-Profile Policy Selection Persistence

    public func loadSelectedPolicies(for profileId: String) -> [String: String] {
        lock.lock()
        defer { lock.unlock() }
        let all = readAllSelectedPoliciesUnlocked()
        return all[profileId] ?? [:]
    }

    public func saveSelectedPolicy(profileId: String, groupName: String, proxyName: String) {
        lock.lock()
        defer { lock.unlock() }
        var all = readAllSelectedPoliciesUnlocked()
        var map = all[profileId] ?? [:]
        map[groupName] = proxyName
        all[profileId] = map
        writeAllSelectedPoliciesUnlocked(all)
    }

    public func saveSelectedPolicies(profileId: String, selections: [String: String]) {
        lock.lock()
        defer { lock.unlock() }
        var all = readAllSelectedPoliciesUnlocked()
        all[profileId] = selections
        writeAllSelectedPoliciesUnlocked(all)
    }

    public func removeSelectedPolicies(for profileId: String) {
        lock.lock()
        defer { lock.unlock() }
        var all = readAllSelectedPoliciesUnlocked()
        if all.removeValue(forKey: profileId) != nil {
            writeAllSelectedPoliciesUnlocked(all)
        }
    }

    private func readAllSelectedPoliciesUnlocked() -> [String: [String: String]] {
        guard let data = try? Data(contentsOf: selectedPoliciesURL),
              let decoded = try? decoder.decode([String: [String: String]].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func writeAllSelectedPoliciesUnlocked(_ all: [String: [String: String]]) {
        if let data = try? encoder.encode(all) {
            try? writePrivateFile(data, to: selectedPoliciesURL)
        }
    }

    public func buildProfile(
        id: String,
        name: String,
        rawContent: String,
        sourceUrl: String?,
        preParsed: ParsedConfig? = nil,
        subscriptionUsage: SubscriptionUsage? = nil
    ) -> ConfigProfile {
        let parsed = preParsed ?? ConfigParser.parse(rawContent)
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return ConfigProfile(
            id: id,
            name: cleanName.isEmpty ? "配置.conf" : cleanName,
            sourceUrl: sourceUrl ?? parsed.managedConfigUrl,
            rawContent: rawContent,
            updatedAtMs: Int64(Date().timeIntervalSince1970 * 1000),
            proxyCount: parsed.proxies.count,
            groupCount: parsed.proxyGroups.count,
            ruleCount: parsed.rules.count,
            isYaml: parsed.isRawYaml,
            subscriptionUsage: subscriptionUsage
        )
    }

    public func runtimeConfigFileURL() -> URL {
        coreHomeDir.appendingPathComponent("runtime.yaml")
    }

    public func writeRuntimeYaml(_ yaml: String) throws -> URL {
        lock.lock()
        defer { lock.unlock() }
        let url = runtimeConfigFileURL()
        guard let data = yaml.data(using: .utf8) else {
            throw CocoaError(.fileWriteInapplicableStringEncoding)
        }
        try writePrivateFile(data, to: url)
        return url
    }
}
