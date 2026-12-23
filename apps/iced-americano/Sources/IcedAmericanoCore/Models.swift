import Foundation

public enum OutboundMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case rule = "RULE"
    case global = "GLOBAL"
    case direct = "DIRECT"

    public var id: String { rawValue }

    public var apiValue: String {
        switch self {
        case .rule: return "rule"
        case .global: return "global"
        case .direct: return "direct"
        }
    }

    public var label: String {
        switch self {
        case .rule: return "规则分流"
        case .global: return "全局代理"
        case .direct: return "直接连接"
        }
    }

    public var shortLabel: String {
        switch self {
        case .rule: return "规则"
        case .global: return "全局"
        case .direct: return "直连"
        }
    }

    public var description: String {
        switch self {
        case .rule: return "按配置文件规则自动分流"
        case .global: return "全部流量通过全局代理出口"
        case .direct: return "所有连接直接访问目标地址"
        }
    }

    public static func fromApi(_ value: String) -> OutboundMode {
        switch value.lowercased() {
        case "global": return .global
        case "direct": return .direct
        default: return .rule
        }
    }
}

public enum ThemeMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case system = "SYSTEM"
    case light = "LIGHT"
    case dark = "DARK"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
}

public enum ProxyRunState: String, Sendable, Equatable {
    case stopped
    case starting
    case running
    case stopping
    case error
}

public struct AppSettings: Codable, Sendable, Equatable {
    public var activeProfileId: String = "default-profile"
    public var outboundMode: OutboundMode = .rule
    public var themeMode: ThemeMode = .system
    public var systemProxyEnabled: Bool = true
    public var enhancedModeEnabled: Bool = false
    public var mixedPort: Int = 6152
    public var allowLan: Bool = false
    public var ipv6Enabled: Bool = false
    public var fakeIpEnabled: Bool = true
    public var showMenuBarSpeed: Bool = true
    public var launchAtLogin: Bool = false
    public var autoStartCore: Bool = false
    public var latencyTestUrl: String = "http://www.gstatic.com/generate_204"
    public var processMatchEnabled: Bool = false
    public var tunStrictRoute: Bool = false
    public var autoUpdateSubscriptions: Bool = true
    public var subscriptionUpdateIntervalHours: Int = 24

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        self.activeProfileId = try c.decodeIfPresent(String.self, forKey: .activeProfileId) ?? d.activeProfileId
        self.outboundMode = try c.decodeIfPresent(OutboundMode.self, forKey: .outboundMode) ?? d.outboundMode
        self.themeMode = try c.decodeIfPresent(ThemeMode.self, forKey: .themeMode) ?? d.themeMode
        self.systemProxyEnabled = try c.decodeIfPresent(Bool.self, forKey: .systemProxyEnabled) ?? d.systemProxyEnabled
        self.enhancedModeEnabled = try c.decodeIfPresent(Bool.self, forKey: .enhancedModeEnabled) ?? d.enhancedModeEnabled
        self.mixedPort = try c.decodeIfPresent(Int.self, forKey: .mixedPort) ?? d.mixedPort
        self.allowLan = try c.decodeIfPresent(Bool.self, forKey: .allowLan) ?? d.allowLan
        self.ipv6Enabled = try c.decodeIfPresent(Bool.self, forKey: .ipv6Enabled) ?? d.ipv6Enabled
        self.fakeIpEnabled = try c.decodeIfPresent(Bool.self, forKey: .fakeIpEnabled) ?? d.fakeIpEnabled
        self.showMenuBarSpeed = try c.decodeIfPresent(Bool.self, forKey: .showMenuBarSpeed) ?? d.showMenuBarSpeed
        self.launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? d.launchAtLogin
        self.autoStartCore = try c.decodeIfPresent(Bool.self, forKey: .autoStartCore) ?? d.autoStartCore
        self.latencyTestUrl = try c.decodeIfPresent(String.self, forKey: .latencyTestUrl) ?? d.latencyTestUrl
        self.processMatchEnabled = try c.decodeIfPresent(Bool.self, forKey: .processMatchEnabled) ?? d.processMatchEnabled
        self.tunStrictRoute = try c.decodeIfPresent(Bool.self, forKey: .tunStrictRoute) ?? d.tunStrictRoute
        self.autoUpdateSubscriptions = try c.decodeIfPresent(Bool.self, forKey: .autoUpdateSubscriptions) ?? d.autoUpdateSubscriptions
        self.subscriptionUpdateIntervalHours = try c.decodeIfPresent(Int.self, forKey: .subscriptionUpdateIntervalHours) ?? d.subscriptionUpdateIntervalHours
    }
}

public struct SubscriptionUsage: Codable, Sendable, Equatable {
    public var uploadBytes: Int64
    public var downloadBytes: Int64
    public var totalBytes: Int64
    public var expireTimestamp: Int64?

    public var usedBytes: Int64 { max(0, uploadBytes) + max(0, downloadBytes) }
    public var remainingBytes: Int64 { max(0, totalBytes - usedBytes) }
    public var usedRatio: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(usedBytes) / Double(totalBytes)))
    }

    public init(uploadBytes: Int64 = 0, downloadBytes: Int64 = 0, totalBytes: Int64 = 0, expireTimestamp: Int64? = nil) {
        self.uploadBytes = uploadBytes
        self.downloadBytes = downloadBytes
        self.totalBytes = totalBytes
        self.expireTimestamp = expireTimestamp
    }
}

public struct LocalOverrideConfig: Codable, Sendable, Equatable {
    public var prependRules: [String] = []
    public var customHosts: [String] = []
    public var extraSkipProxy: [String] = []
    public var extraFakeIpFilters: [String] = []
    public var extraRouteExcludes: [String] = []

    public var isEmpty: Bool {
        prependRules.isEmpty && customHosts.isEmpty && extraSkipProxy.isEmpty &&
        extraFakeIpFilters.isEmpty && extraRouteExcludes.isEmpty
    }

    public var totalCount: Int {
        prependRules.count + customHosts.count + extraSkipProxy.count +
        extraFakeIpFilters.count + extraRouteExcludes.count
    }

    public init(
        prependRules: [String] = [],
        customHosts: [String] = [],
        extraSkipProxy: [String] = [],
        extraFakeIpFilters: [String] = [],
        extraRouteExcludes: [String] = []
    ) {
        self.prependRules = prependRules
        self.customHosts = customHosts
        self.extraSkipProxy = extraSkipProxy
        self.extraFakeIpFilters = extraFakeIpFilters
        self.extraRouteExcludes = extraRouteExcludes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.prependRules = try c.decodeIfPresent([String].self, forKey: .prependRules) ?? []
        self.customHosts = try c.decodeIfPresent([String].self, forKey: .customHosts) ?? []
        self.extraSkipProxy = try c.decodeIfPresent([String].self, forKey: .extraSkipProxy) ?? []
        self.extraFakeIpFilters = try c.decodeIfPresent([String].self, forKey: .extraFakeIpFilters) ?? []
        self.extraRouteExcludes = try c.decodeIfPresent([String].self, forKey: .extraRouteExcludes) ?? []
    }
}

public struct ConfigProfile: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var sourceUrl: String?
    public var rawContent: String
    public var updatedAtMs: Int64
    public var proxyCount: Int
    public var groupCount: Int
    public var ruleCount: Int
    public var isYaml: Bool
    public var subscriptionUsage: SubscriptionUsage?

    public init(
        id: String,
        name: String,
        sourceUrl: String? = nil,
        rawContent: String,
        updatedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        proxyCount: Int = 0,
        groupCount: Int = 0,
        ruleCount: Int = 0,
        isYaml: Bool = false,
        subscriptionUsage: SubscriptionUsage? = nil
    ) {
        self.id = id
        self.name = name
        self.sourceUrl = sourceUrl
        self.rawContent = rawContent
        self.updatedAtMs = updatedAtMs
        self.proxyCount = proxyCount
        self.groupCount = groupCount
        self.ruleCount = ruleCount
        self.isYaml = isYaml
        self.subscriptionUsage = subscriptionUsage
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.sourceUrl = try c.decodeIfPresent(String.self, forKey: .sourceUrl)
        self.rawContent = try c.decode(String.self, forKey: .rawContent)
        self.updatedAtMs = try c.decodeIfPresent(Int64.self, forKey: .updatedAtMs) ?? Int64(Date().timeIntervalSince1970 * 1000)
        self.proxyCount = try c.decodeIfPresent(Int.self, forKey: .proxyCount) ?? 0
        self.groupCount = try c.decodeIfPresent(Int.self, forKey: .groupCount) ?? 0
        self.ruleCount = try c.decodeIfPresent(Int.self, forKey: .ruleCount) ?? 0
        self.isYaml = try c.decodeIfPresent(Bool.self, forKey: .isYaml) ?? false
        self.subscriptionUsage = try c.decodeIfPresent(SubscriptionUsage.self, forKey: .subscriptionUsage)
    }
}

public struct ConfigGeneral: Sendable, Equatable {
    public var logLevel: String = "info"
    public var ipv6: Bool = false
    public var dnsServers: [String] = ["223.5.5.5", "119.29.29.29", "8.8.8.8"]
    public var encryptedDnsServers: [String] = []
    public var skipProxy: [String] = []
    public var alwaysRealIp: [String] = []
    public var proxyTestUrl: String = "http://www.gstatic.com/generate_204"
    public var internetTestUrl: String = "http://connectivitycheck.platform.hicloud.com/generate_204"
    public var testTimeout: Int = 5

    public init() {}
}

public struct ParsedProxy: Sendable, Equatable {
    public var name: String
    public var type: String
    public var server: String
    public var port: Int
    public var params: [String: String]
    public var rawLine: String

    public init(name: String, type: String, server: String, port: Int, params: [String: String] = [:], rawLine: String = "") {
        self.name = name
        self.type = type
        self.server = server
        self.port = port
        self.params = params
        self.rawLine = rawLine
    }
}

public struct ParsedProxyGroup: Sendable, Equatable {
    public var name: String
    public var type: String
    public var proxies: [String]
    public var policyPath: String?
    public var policyRegexFilter: String?
    public var includeOtherGroups: [String]
    public var includeAllProxies: Bool
    public var url: String
    public var interval: Int
    public var tolerance: Int
    public var hidden: Bool

    public init(
        name: String,
        type: String,
        proxies: [String] = [],
        policyPath: String? = nil,
        policyRegexFilter: String? = nil,
        includeOtherGroups: [String] = [],
        includeAllProxies: Bool = false,
        url: String = "http://www.gstatic.com/generate_204",
        interval: Int = 600,
        tolerance: Int = 100,
        hidden: Bool = false
    ) {
        self.name = name
        self.type = type
        self.proxies = proxies
        self.policyPath = policyPath
        self.policyRegexFilter = policyRegexFilter
        self.includeOtherGroups = includeOtherGroups
        self.includeAllProxies = includeAllProxies
        self.url = url
        self.interval = interval
        self.tolerance = tolerance
        self.hidden = hidden
    }
}

public struct ParsedRule: Sendable, Equatable, Identifiable {
    public var id: String { "\(index)_\(type)_\(matcher)_\(policy)" }
    public var index: Int
    public var type: String
    public var matcher: String
    public var policy: String
    public var noResolve: Bool
    public var rawLine: String

    public init(index: Int = 0, type: String, matcher: String, policy: String, noResolve: Bool = false, rawLine: String = "") {
        self.index = index
        self.type = type
        self.matcher = matcher
        self.policy = policy
        self.noResolve = noResolve
        self.rawLine = rawLine
    }
}

public struct ParsedHost: Sendable, Equatable, Identifiable {
    public var id: String { "\(domain)=\(value)" }
    public var domain: String
    public var value: String

    public init(domain: String, value: String) {
        self.domain = domain
        self.value = value
    }
}

public struct WireGuardSection: Sendable, Equatable {
    public var name: String
    public var privateKey: String
    public var selfIp: String
    public var selfIpV6: String
    public var mtu: Int
    public var dnsServer: String
    public var peerPublicKey: String
    public var peerEndpoint: String
    public var peerPresharedKey: String
    public var peerReserved: [Int]
}

public struct ParsedConfig: Sendable, Equatable {
    public var managedConfigUrl: String?
    public var managedIntervalSec: Int = 86400
    public var isRawYaml: Bool = false
    public var general: ConfigGeneral = ConfigGeneral()
    public var proxies: [ParsedProxy] = []
    public var proxyGroups: [ParsedProxyGroup] = []
    public var rules: [ParsedRule] = []
    public var hosts: [ParsedHost] = []
    public var wireGuardSections: [String: WireGuardSection] = [:]
    public var warnings: [String] = []

    public init() {}
}

public struct ProxyGroupUI: Sendable, Identifiable, Equatable {
    public var id: String { name }
    public var name: String
    public var type: String
    public var now: String
    public var all: [String]
    public var hidden: Bool
    public var isTesting: Bool

    public init(name: String, type: String, now: String, all: [String], hidden: Bool = false, isTesting: Bool = false) {
        self.name = name
        self.type = type
        self.now = now
        self.all = all
        self.hidden = hidden
        self.isTesting = isTesting
    }
}

public struct ProxyNodeUI: Sendable, Identifiable, Equatable {
    public var id: String { name }
    public var name: String
    public var type: String
    public var delayMs: Int?

    public init(name: String, type: String, delayMs: Int? = nil) {
        self.name = name
        self.type = type
        self.delayMs = delayMs
    }
}

public struct TrafficSample: Sendable, Equatable {
    public var upBytesPerSec: Int64
    public var downBytesPerSec: Int64
    public var timestamp: TimeInterval

    public init(upBytesPerSec: Int64 = 0, downBytesPerSec: Int64 = 0, timestamp: TimeInterval = Date().timeIntervalSinceReferenceDate) {
        self.upBytesPerSec = upBytesPerSec
        self.downBytesPerSec = downBytesPerSec
        self.timestamp = timestamp
    }
}

public struct ActiveConnection: Sendable, Identifiable, Equatable {
    public var id: String
    public var host: String
    public var destinationIP: String
    public var destinationPort: String
    public var sourceIP: String
    public var sourcePort: String
    public var network: String
    public var connectionType: String
    public var process: String
    public var processPath: String
    public var rule: String
    public var rulePayload: String
    public var chains: [String]
    public var uploadBytes: Int64
    public var downloadBytes: Int64
    public var startDate: Date
    public var isActive: Bool

    public var primaryPolicy: String {
        chains.last ?? "DIRECT"
    }

    public var displayTarget: String {
        let h = host.isEmpty ? destinationIP : host
        return destinationPort.isEmpty ? h : "\(h):\(destinationPort)"
    }

    public var displayRule: String {
        if rulePayload.isEmpty { return rule.isEmpty ? "MATCH" : rule }
        return "\(rule), \(rulePayload)"
    }

    public init(
        id: String,
        host: String,
        destinationIP: String,
        destinationPort: String,
        sourceIP: String,
        sourcePort: String,
        network: String,
        connectionType: String,
        process: String,
        processPath: String,
        rule: String,
        rulePayload: String,
        chains: [String],
        uploadBytes: Int64,
        downloadBytes: Int64,
        startDate: Date,
        isActive: Bool = true
    ) {
        self.id = id
        self.host = host
        self.destinationIP = destinationIP
        self.destinationPort = destinationPort
        self.sourceIP = sourceIP
        self.sourcePort = sourcePort
        self.network = network
        self.connectionType = connectionType
        self.process = process
        self.processPath = processPath
        self.rule = rule
        self.rulePayload = rulePayload
        self.chains = chains
        self.uploadBytes = uploadBytes
        self.downloadBytes = downloadBytes
        self.startDate = startDate
        self.isActive = isActive
    }
}

public struct CoreLogEntry: Sendable, Identifiable, Equatable {
    public var id: Int64
    public var timestamp: String
    public var level: String
    public var payload: String

    public init(id: Int64, timestamp: String, level: String, payload: String) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.payload = payload
    }
}

public struct DiagnosticResult: Sendable, Equatable {
    public var exitIp: String = "--"
    public var exitRegion: String = "--"
    public var appleLatencyMs: Int?
    public var googleLatencyMs: Int?
    public var githubLatencyMs: Int?
    public var cloudflareLatencyMs: Int?
    public var baiduLatencyMs: Int?
    public var isRunning: Bool = false

    public init() {}
}

public struct HelperStatus: Sendable, Equatable {
    public var installed: Bool = false
    public var running: Bool = false
    public var version: String = ""
    public var coreVersion: String = ""
    public var pid: Int = 0

    public init(installed: Bool = false, running: Bool = false, version: String = "", coreVersion: String = "", pid: Int = 0) {
        self.installed = installed
        self.running = running
        self.version = version
        self.coreVersion = coreVersion
        self.pid = pid
    }
}
