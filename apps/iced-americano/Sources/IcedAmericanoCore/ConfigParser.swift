import CryptoKit
import Darwin
import Foundation

public struct MacRuntimeConfigOptions: Sendable {
    public var outboundMode: OutboundMode
    public var enhancedMode: Bool
    public var mixedPort: Int
    public var allowLan: Bool
    public var ipv6Enabled: Bool
    public var fakeIpEnabled: Bool
    public var dnsPort: Int
    public var processMatchEnabled: Bool
    public var tunStrictRoute: Bool
    public var overrides: LocalOverrideConfig

    public init(
        outboundMode: OutboundMode = .rule,
        enhancedMode: Bool = false,
        mixedPort: Int = 6152,
        allowLan: Bool = false,
        ipv6Enabled: Bool = false,
        fakeIpEnabled: Bool = true,
        dnsPort: Int = 1053,
        processMatchEnabled: Bool = false,
        tunStrictRoute: Bool = false,
        overrides: LocalOverrideConfig = LocalOverrideConfig()
    ) {
        self.outboundMode = outboundMode
        self.enhancedMode = enhancedMode
        self.mixedPort = mixedPort
        self.allowLan = allowLan
        self.ipv6Enabled = ipv6Enabled
        self.fakeIpEnabled = fakeIpEnabled
        self.dnsPort = dnsPort
        self.processMatchEnabled = processMatchEnabled
        self.tunStrictRoute = tunStrictRoute
        self.overrides = overrides
    }
}

public enum ConfigParser {
    private static let builtinPolicies: Set<String> = ["DIRECT", "REJECT", "REJECT-DROP", "PASS"]
    private static let supportedLeafRules: Set<String> = [
        "DOMAIN", "DOMAIN-SUFFIX", "DOMAIN-KEYWORD", "DOMAIN-REGEX", "DOMAIN-WILDCARD",
        "GEOIP", "GEOSITE", "IP-CIDR", "IP-CIDR6", "SRC-IP-CIDR",
        "DST-PORT", "SRC-PORT", "IN-PORT", "NETWORK",
        "PROCESS-NAME", "PROCESS-PATH", "UID", "DSCP"
    ]

    public static func isLikelyYaml(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("#!managed-config") { return false }
        let lines = trimmed.components(separatedBy: .newlines).prefix(60)
        for line in lines {
            let t = line.trimmingCharacters(in: .whitespaces).lowercased()
            if t == "[general]" || t == "[proxy]" || t == "[proxy group]" || t == "[rule]" {
                return false
            }
        }
        for line in lines {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("proxies:") || t.hasPrefix("proxy-groups:") || t.hasPrefix("rules:") {
                return true
            }
        }
        return false
    }

    public static func parse(_ rawContent: String) -> ParsedConfig {
        if isLikelyYaml(rawContent) {
            return parseYamlSummary(rawContent)
        }

        var result = ParsedConfig()
        var currentSection = ""
        var currentWgName: String?
        var wgDrafts: [String: [String: String]] = [:]
        var ruleIdx = 0

        let lines = rawContent.components(separatedBy: .newlines)
        for (index, rawLine) in lines.enumerated() {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }

            if index == 0 && trimmed.lowercased().hasPrefix("#!managed-config") {
                let rest = String(trimmed.dropFirst("#!MANAGED-CONFIG".count))
                    .trimmingCharacters(in: .whitespaces)
                let tokens = rest.split(whereSeparator: \.isWhitespace).map(String.init)
                if let first = tokens.first, first.lowercased().hasPrefix("http") {
                    result.managedConfigUrl = first
                }
                for tok in tokens.dropFirst() {
                    if tok.lowercased().hasPrefix("interval="),
                       let v = Int(tok.dropFirst("interval=".count)) {
                        result.managedIntervalSec = v
                    }
                }
                continue
            }

            if trimmed.hasPrefix("#") || trimmed.hasPrefix(";") || trimmed.hasPrefix("//") {
                continue
            }

            if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
                let sec = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                if sec.lowercased().hasPrefix("wireguard ") {
                    currentSection = "wireguard"
                    let wgName = String(sec.dropFirst("wireguard ".count)).trimmingCharacters(in: .whitespaces)
                    currentWgName = wgName
                    if wgDrafts[wgName] == nil { wgDrafts[wgName] = [:] }
                } else {
                    currentSection = sec.lowercased()
                    currentWgName = nil
                }
                continue
            }

            let line = stripInlineComment(trimmed)
            if line.isEmpty { continue }

            switch currentSection {
            case "general":
                parseGeneralLine(line, into: &result.general)
            case "proxy":
                if let proxy = parseProxyLine(line, warnings: &result.warnings) {
                    result.proxies.append(proxy)
                }
            case "proxy group":
                if let group = parseProxyGroupLine(line, defaultTestUrl: result.general.proxyTestUrl, warnings: &result.warnings) {
                    result.proxyGroups.append(group)
                }
            case "rule":
                if var rule = parseRuleLine(line) {
                    rule.index = ruleIdx
                    ruleIdx += 1
                    result.rules.append(rule)
                }
            case "host":
                if let eqIdx = line.firstIndex(of: "=") {
                    let domain = String(line[..<eqIdx]).trimmingCharacters(in: .whitespaces)
                    let value = String(line[line.index(after: eqIdx)...]).trimmingCharacters(in: .whitespaces)
                    if !domain.isEmpty && !value.isEmpty && !value.hasPrefix("server:") {
                        result.hosts.append(ParsedHost(domain: domain, value: value))
                    }
                }
            case "wireguard":
                guard let wgName = currentWgName, let eqIdx = line.firstIndex(of: "=") else { continue }
                let k = String(line[..<eqIdx]).trimmingCharacters(in: .whitespaces).lowercased()
                let v = String(line[line.index(after: eqIdx)...]).trimmingCharacters(in: .whitespaces)
                wgDrafts[wgName, default: [:]][k] = v
            default:
                break
            }
        }

        for (wgName, kv) in wgDrafts {
            var peerPub = ""
            var peerEndpoint = ""
            var peerPsk = ""
            var peerReserved: [Int] = []
            if let peerRaw = kv["peer"], !peerRaw.isEmpty {
                var inner = peerRaw.trimmingCharacters(in: .whitespaces)
                if inner.hasPrefix("(") { inner.removeFirst() }
                if inner.hasSuffix(")") { inner.removeLast() }
                for part in splitCsvRespectingQuotes(inner) {
                    guard let eq = part.firstIndex(of: "=") else { continue }
                    let pk = String(part[..<eq]).trimmingCharacters(in: .whitespaces).lowercased()
                    let pv = String(part[part.index(after: eq)...]).trimmingCharacters(in: CharacterSet(charactersIn: " \""))
                    switch pk {
                    case "public-key": peerPub = pv
                    case "endpoint": peerEndpoint = pv
                    case "preshared-key": peerPsk = pv
                    case "client-id":
                        peerReserved = pv.split(separator: "/").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                    default: break
                    }
                }
            }
            result.wireGuardSections[wgName] = WireGuardSection(
                name: wgName,
                privateKey: (kv["private-key"] ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "\"")),
                selfIp: (kv["self-ip"] ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "\"")),
                selfIpV6: (kv["self-ip-v6"] ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "\"")),
                mtu: Int(kv["mtu"] ?? "") ?? 1280,
                dnsServer: (kv["dns-server"] ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "\"")),
                peerPublicKey: peerPub,
                peerEndpoint: peerEndpoint,
                peerPresharedKey: peerPsk,
                peerReserved: peerReserved
            )
        }

        return result
    }

    private static func parseYamlSummary(_ rawYaml: String) -> ParsedConfig {
        var inSection = ""
        var sectionItemIndent: Int?
        var proxyNames: [String] = []
        var groupNames: [String] = []
        var rules: [ParsedRule] = []
        var ruleIdx = 0

        func extractYamlName(from line: String) -> String? {
            guard let range = line.range(of: #"name\s*:\s*([^,}#\n]+)"#, options: .regularExpression) else { return nil }
            let matched = String(line[range])
            guard let colon = matched.firstIndex(of: ":") else { return nil }
            let raw = String(matched[matched.index(after: colon)...])
                .trimmingCharacters(in: CharacterSet(charactersIn: " '\""))
            return raw.isEmpty ? nil : raw
        }

        for rawLine in rawYaml.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed == "---" || trimmed == "..." { continue }
            let indent = rawLine.prefix { $0 == " " || $0 == "\t" }.count
            if indent == 0 && !trimmed.hasPrefix("-") {
                inSection = String(trimmed.prefix { $0 != ":" }).lowercased()
                sectionItemIndent = nil
                continue
            }
            if trimmed.hasPrefix("- ") {
                if inSection == "proxies" || inSection == "proxy-groups" {
                    if sectionItemIndent == nil { sectionItemIndent = indent }
                    if indent == sectionItemIndent {
                        let name = extractYamlName(from: trimmed)
                        if inSection == "proxies" {
                            proxyNames.append(name ?? "Node \(proxyNames.count + 1)")
                        } else {
                            groupNames.append(name ?? "Group \(groupNames.count + 1)")
                        }
                    }
                } else if inSection == "rules" {
                    let ruleStr = String(trimmed.dropFirst(2))
                        .trimmingCharacters(in: CharacterSet(charactersIn: " '\""))
                    if var r = parseRuleLine(ruleStr) {
                        r.index = ruleIdx
                        ruleIdx += 1
                        rules.append(r)
                    }
                }
            } else if (inSection == "proxies" || inSection == "proxy-groups"),
                      let baseIndent = sectionItemIndent, indent > baseIndent,
                      trimmed.hasPrefix("name:") {
                if let name = extractYamlName(from: trimmed) {
                    if inSection == "proxies", !proxyNames.isEmpty {
                        proxyNames[proxyNames.count - 1] = name
                    } else if inSection == "proxy-groups", !groupNames.isEmpty {
                        groupNames[groupNames.count - 1] = name
                    }
                }
            }
        }

        var parsed = ParsedConfig()
        parsed.isRawYaml = true
        parsed.proxies = proxyNames.map { ParsedProxy(name: $0, type: "yaml", server: "", port: 0) }
        parsed.proxyGroups = groupNames.map { ParsedProxyGroup(name: $0, type: "select") }
        parsed.rules = rules
        return parsed
    }

    private static func parseGeneralLine(_ line: String, into general: inout ConfigGeneral) {
        guard let eqIdx = line.firstIndex(of: "=") else { return }
        let key = String(line[..<eqIdx]).trimmingCharacters(in: .whitespaces).lowercased()
        let value = String(line[line.index(after: eqIdx)...]).trimmingCharacters(in: .whitespaces)
        switch key {
        case "loglevel":
            switch value.lowercased() {
            case "verbose": general.logLevel = "debug"
            case "notify": general.logLevel = "info"
            case "warning": general.logLevel = "warning"
            case "error": general.logLevel = "error"
            default: general.logLevel = "info"
            }
        case "ipv6":
            general.ipv6 = value.lowercased() == "true"
        case "dns-server":
            let list = value.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && $0.lowercased() != "system" && $0.lowercased() != "local" }
            if !list.isEmpty { general.dnsServers = list }
        case "encrypted-dns-server":
            general.encryptedDnsServers = value.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && $0.lowercased() != "off" }
        case "skip-proxy":
            general.skipProxy = value.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        case "always-real-ip":
            general.alwaysRealIp = value.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        case "proxy-test-url":
            if value.hasPrefix("http") { general.proxyTestUrl = value }
        case "internet-test-url":
            if value.hasPrefix("http") { general.internetTestUrl = value }
        case "test-timeout":
            if let v = Int(value) { general.testTimeout = v }
        default:
            break
        }
    }

    private static func splitAssignment(_ line: String, knownTypes: Set<String>) -> (name: String, rhs: String)? {
        // Prefer the '=' whose trimmed RHS starts with a known proxy/group type (handles names like "HK 01 | 倍率=1.5x = ss, ...").
        var idx = line.startIndex
        while let eq = line[idx...].firstIndex(of: "=") {
            let rhs = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            let firstTok = String(rhs.prefix { $0 != "," }).trimmingCharacters(in: .whitespaces).lowercased()
            if knownTypes.contains(firstTok) {
                let name = String(line[..<eq]).trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { return (name, rhs) }
            }
            idx = line.index(after: eq)
        }
        guard let eqIdx = line.firstIndex(of: "=") else { return nil }
        let name = String(line[..<eqIdx]).trimmingCharacters(in: .whitespaces)
        let rhs = String(line[line.index(after: eqIdx)...]).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : (name, rhs)
    }

    private static func parseProxyLine(_ line: String, warnings: inout [String]) -> ParsedProxy? {
        let proxyTypes: Set<String> = [
            "ss", "custom", "vmess", "trojan", "snell", "vless", "hysteria2", "tuic", "tuic-v5",
            "anytls", "http", "https", "socks5", "socks5-tls", "wireguard",
            "direct", "reject", "reject-tinygif", "reject-drop", "reject-no-drop"
        ]
        guard let (name, rhs) = splitAssignment(line, knownTypes: proxyTypes) else { return nil }
        let tokens = splitCsvRespectingQuotes(rhs)
        guard let first = tokens.first else { return nil }

        let type = first.trimmingCharacters(in: .whitespaces).lowercased()
        if ["direct", "reject", "reject-tinygif", "reject-drop", "reject-no-drop"].contains(type) {
            return ParsedProxy(name: name, type: type, server: "", port: 0, rawLine: line)
        }
        if type == "wireguard" {
            return ParsedProxy(name: name, type: "wireguard", server: "", port: 0, params: parseKeyValueParams(Array(tokens.dropFirst())), rawLine: line)
        }
        guard tokens.count >= 3 else {
            warnings.append("Skipped malformed proxy: \(name)")
            return nil
        }

        let server = tokens[1].trimmingCharacters(in: .whitespaces)
        guard !server.isEmpty, let port = Int(tokens[2].trimmingCharacters(in: .whitespaces)), (1...65535).contains(port) else {
            warnings.append("Invalid server/port for proxy: \(name)")
            return nil
        }

        let knownProxyParamKeys: Set<String> = [
            "encrypt-method", "password", "username", "obfs", "obfs-host", "obfs-uri",
            "udp-relay", "tfo", "tls", "sni", "skip-cert-verify", "ws", "ws-path", "ws-headers",
            "vmess-aead", "psk", "version", "reuse", "flow", "reality-public-key", "reality-short-id",
            "client-fingerprint", "fingerprint", "grpc-service-name", "alpn",
            "download-bandwidth", "obfs-password", "port-hopping", "token", "uuid", "section-name",
            "underlying-proxy", "dialer-proxy", "interface", "ip-version", "test-url", "block-quic", "ecn",
            "shadow-tls-password", "shadow-tls-sni", "shadow-tls-version"
        ]
        func isNamedProxyOption(_ token: String) -> Bool {
            guard let eq = token.firstIndex(of: "=") else { return false }
            let key = String(token[..<eq]).trimmingCharacters(in: .whitespaces).lowercased()
            return knownProxyParamKeys.contains(key)
        }

        var params: [String: String] = [:]
        let extra = Array(tokens.dropFirst(3))
        // Note: SS-2022 Base64 passwords often end with '=' padding, so check against known option keys!
        if (type == "ss" || type == "custom") && extra.count >= 2 && !isNamedProxyOption(extra[0]) && !isNamedProxyOption(extra[1]) {
            params["encrypt-method"] = extra[0].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            params["password"] = extra[1].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            for (k, v) in parseKeyValueParams(Array(extra.dropFirst(2))) { params[k] = v }
        } else if ["http", "https", "socks5", "socks5-tls"].contains(type) && !extra.isEmpty && !isNamedProxyOption(extra[0]) {
            params["username"] = extra[0].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            if extra.count >= 2 && !isNamedProxyOption(extra[1]) {
                params["password"] = extra[1].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
                for (k, v) in parseKeyValueParams(Array(extra.dropFirst(2))) { params[k] = v }
            } else {
                for (k, v) in parseKeyValueParams(Array(extra.dropFirst())) { params[k] = v }
            }
        } else {
            params = parseKeyValueParams(extra)
        }

        return ParsedProxy(
            name: name,
            type: type == "custom" ? "ss" : type,
            server: server,
            port: port,
            params: params,
            rawLine: line
        )
    }

    private static func parseProxyGroupLine(_ line: String, defaultTestUrl: String, warnings: inout [String]) -> ParsedProxyGroup? {
        let groupTypes: Set<String> = ["select", "ssid", "subnet", "url-test", "smart", "fallback", "load-balance"]
        guard let (name, rhs) = splitAssignment(line, knownTypes: groupTypes) else { return nil }
        let tokens = splitCsvRespectingQuotes(rhs)
        guard let first = tokens.first else { return nil }

        let rawType = first.trimmingCharacters(in: .whitespaces).lowercased()
        let mappedType: String
        switch rawType {
        case "select", "ssid", "subnet": mappedType = "select"
        case "url-test", "smart": mappedType = "url-test"
        case "fallback": mappedType = "fallback"
        case "load-balance": mappedType = "load-balance"
        default:
            warnings.append("Unknown group type '\(rawType)' for '\(name)', mapped to select")
            mappedType = "select"
        }

        let knownGroupOptions: Set<String> = [
            "policy-path", "policy-regex-filter", "include-other-group", "include-all-proxies",
            "url", "interval", "tolerance", "hidden", "default", "update-interval",
            "no-alert", "evaluate-before-use", "timeout", "max-failed-times", "icon-url",
            "external-policy-modifier", "persistent", "use-default-interface-if-available"
        ]

        var members: [String] = []
        var policyPath: String?
        var regexFilter: String?
        var includeOtherGroups: [String] = []
        var includeAllProxies = false
        var testUrl = defaultTestUrl
        var interval = 600
        var tolerance = 100
        var hidden = false

        for tok in tokens.dropFirst() {
            let t = tok.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { continue }
            if let eq = t.firstIndex(of: "=") {
                let k = String(t[..<eq]).trimmingCharacters(in: .whitespaces).lowercased()
                let v = String(t[t.index(after: eq)...]).trimmingCharacters(in: CharacterSet(charactersIn: " \""))
                if knownGroupOptions.contains(k) {
                    switch k {
                    case "policy-path": policyPath = v
                    case "policy-regex-filter": regexFilter = v
                    case "include-other-group":
                        includeOtherGroups.append(contentsOf: v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
                    case "include-all-proxies":
                        includeAllProxies = v.lowercased() == "true" || v == "1"
                    case "url": if v.hasPrefix("http") { testUrl = v }
                    case "interval": if let iv = Int(v) { interval = iv }
                    case "tolerance": if let tv = Int(v) { tolerance = tv }
                    case "hidden": hidden = v.lowercased() == "true" || v == "1"
                    case "default":
                        if !v.isEmpty { members.insert(v, at: 0) }
                    default:
                        break
                    }
                    continue
                }
            }
            members.append(normalizePolicyName(t))
        }

        return ParsedProxyGroup(
            name: name,
            type: mappedType,
            proxies: orderedUnique(members),
            policyPath: policyPath,
            policyRegexFilter: regexFilter,
            includeOtherGroups: includeOtherGroups,
            includeAllProxies: includeAllProxies,
            url: testUrl,
            interval: interval,
            tolerance: tolerance,
            hidden: hidden
        )
    }

    private static func parseRuleLine(_ line: String) -> ParsedRule? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        let upper = trimmed.uppercased()
        if upper.hasPrefix("AND,") || upper.hasPrefix("OR,") || upper.hasPrefix("NOT,") {
            guard let firstComma = trimmed.firstIndex(of: ",") else { return nil }
            let type = String(trimmed[..<firstComma]).trimmingCharacters(in: .whitespaces).uppercased()
            let afterType = String(trimmed[trimmed.index(after: firstComma)...]).trimmingCharacters(in: .whitespaces)
            var noResolve = false
            // Strip trailing options like ',no-resolve' or ',notification-text=...' after the closing ')' of the expression
            if let closeIdx = afterType.lastIndex(of: ")"), closeIdx < afterType.index(before: afterType.endIndex) {
                let condition = String(afterType[...closeIdx]).trimmingCharacters(in: .whitespaces)
                let tail = String(afterType[afterType.index(after: closeIdx)...])
                let tailParts = splitCsvRespectingQuotes(tail).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                if let rawPolicy = tailParts.first {
                    noResolve = tailParts.dropFirst().contains { $0.lowercased() == "no-resolve" }
                    return ParsedRule(type: type, matcher: condition, policy: normalizePolicyName(rawPolicy), noResolve: noResolve, rawLine: trimmed)
                }
            }
            if let lastComma = afterType.lastIndex(of: ",") {
                let condition = String(afterType[..<lastComma]).trimmingCharacters(in: .whitespaces)
                let policy = normalizePolicyName(String(afterType[afterType.index(after: lastComma)...]))
                return ParsedRule(type: type, matcher: condition, policy: policy, noResolve: noResolve, rawLine: trimmed)
            }
        }

        let parts = splitCsvRespectingQuotes(trimmed)
        guard parts.count >= 2 else { return nil }
        let type = parts[0].trimmingCharacters(in: .whitespaces).uppercased()
        if type == "FINAL" || type == "MATCH" {
            return ParsedRule(type: "MATCH", matcher: "", policy: normalizePolicyName(parts[1]), rawLine: trimmed)
        }
        guard parts.count >= 3 else { return nil }
        let matcher = parts[1].trimmingCharacters(in: .whitespaces)
        let policy = normalizePolicyName(parts[2])
        let noResolve = parts.dropFirst(3).contains { $0.trimmingCharacters(in: .whitespaces).lowercased() == "no-resolve" }
        return ParsedRule(type: type, matcher: matcher, policy: policy, noResolve: noResolve, rawLine: trimmed)
    }

    public static func toMihomoYaml(_ rawContent: String, options: MacRuntimeConfigOptions) -> String {
        let parsed = parse(rawContent)
        if parsed.isRawYaml {
            return injectRuntimeIntoRawYaml(rawContent, options: options)
        }
        return buildMihomoYaml(parsed: parsed, options: options)
    }

    public static func parseOverrideRules(_ rawLines: [String]) -> [ParsedRule] {
        var out: [ParsedRule] = []
        var idx = -1
        for raw in rawLines {
            let trimmed = stripInlineComment(raw.trimmingCharacters(in: .whitespacesAndNewlines))
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix(";") || trimmed.hasPrefix("//") {
                continue
            }
            if var r = parseRuleLine(trimmed) {
                r.index = idx
                idx -= 1
                out.append(r)
            }
        }
        return out
    }

    public static func parseOverrideHosts(_ rawLines: [String]) -> [ParsedHost] {
        var out: [ParsedHost] = []
        for raw in rawLines {
            let trimmed = stripInlineComment(raw.trimmingCharacters(in: .whitespacesAndNewlines))
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix(";") || trimmed.hasPrefix("//") {
                continue
            }
            if let eqIdx = trimmed.firstIndex(of: "=") {
                let domain = String(trimmed[..<eqIdx]).trimmingCharacters(in: .whitespaces)
                let value = String(trimmed[trimmed.index(after: eqIdx)...]).trimmingCharacters(in: .whitespaces)
                if !domain.isEmpty && !value.isEmpty {
                    out.append(ParsedHost(domain: domain, value: value))
                }
            } else if let colonIdx = trimmed.firstIndex(of: ":") {
                let domain = String(trimmed[..<colonIdx]).trimmingCharacters(in: .whitespaces)
                let value = String(trimmed[trimmed.index(after: colonIdx)...]).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                if !domain.isEmpty && !value.isEmpty {
                    out.append(ParsedHost(domain: domain, value: value))
                }
            }
        }
        return out
    }

    private static func emitOverrideRuleLines(_ overrides: LocalOverrideConfig, resolvePolicy: (String) -> String) -> [String] {
        var emitted: [String] = []
        for rule in parseOverrideRules(overrides.prependRules) {
            let policy = resolvePolicy(rule.policy)
            switch rule.type {
            case "MATCH", "FINAL":
                emitted.append("MATCH,\(policy)")
            case "AND", "OR", "NOT":
                if let expr = translateLogicalExpression(rule.matcher) {
                    emitted.append("\(rule.type),\(expr),\(policy)")
                }
            default:
                if let (t, p) = translateLeafRule(rule.type, rule.matcher) {
                    let supportsNoResolve = ["IP-CIDR", "IP-CIDR6", "GEOIP"].contains(t)
                    let suffix = (rule.noResolve && supportsNoResolve) ? ",no-resolve" : ""
                    emitted.append("\(t),\(p),\(policy)\(suffix)")
                }
            }
        }
        return emitted
    }

    private static func injectRuntimeIntoRawYaml(_ rawYaml: String, options: MacRuntimeConfigOptions) -> String {
        var controlled: Set<String> = [
            "mode", "tun", "external-controller", "secret", "find-process-mode",
            "allow-lan", "mixed-port", "port", "socks-port", "ipv6", "bind-address",
            "profile", "log-level", "unified-delay", "tcp-concurrent", "geodata-mode", "sniffer"
        ]
        if options.enhancedMode || !options.overrides.extraFakeIpFilters.isEmpty {
            controlled.insert("dns")
        }
        var filtered: [String] = []
        var skipping = false
        var hasTopLevelHosts = false
        var hasTopLevelRules = false
        for line in rawYaml.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed == "---" || trimmed == "..." { continue }
            let isTopLevel = !line.isEmpty && !line.first!.isWhitespace && !trimmed.hasPrefix("#")
            if isTopLevel {
                let key = String(line.prefix { $0 != ":" }).trimmingCharacters(in: .whitespaces).lowercased()
                skipping = controlled.contains(key)
                if !skipping && key == "hosts" { hasTopLevelHosts = true }
                if !skipping && key == "rules" { hasTopLevelRules = true }
            }
            if !skipping {
                filtered.append(line)
            }
        }

        let overrideHosts = parseOverrideHosts(options.overrides.customHosts)
        let overrideHostKeys = Set(overrideHosts.map { $0.domain.lowercased() })
        let overrideRuleLines = emitOverrideRuleLines(options.overrides) { normalizePolicyName($0) }

        // Inject prepend rules right after `rules:` (normalizing `rules: []`)
        // and custom hosts right after `hosts:` (normalizing `hosts: {}` and removing duplicate overridden keys).
        var mergedBody: [String] = []
        var injectedRules = false
        var injectedHosts = false
        var inHostsBlock = false

        for line in filtered {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            let isTopLevel = !line.isEmpty && !line.first!.isWhitespace && !trimmed.hasPrefix("#")

            if isTopLevel {
                inHostsBlock = false
                let key = String(line.prefix { $0 != ":" }).trimmingCharacters(in: .whitespaces).lowercased()
                if key == "rules" && !injectedRules && !overrideRuleLines.isEmpty {
                    let afterColon = line.firstIndex(of: ":").map { String(line[line.index(after: $0)...]).trimmingCharacters(in: .whitespaces) } ?? ""
                    if afterColon == "[]" || afterColon == "null" || afterColon == "~" {
                        mergedBody.append("rules:")
                    } else {
                        mergedBody.append(line)
                    }
                    for r in overrideRuleLines {
                        mergedBody.append("  - \(yamlQuote(r))")
                    }
                    injectedRules = true
                    continue
                } else if key == "hosts" && !injectedHosts && !overrideHosts.isEmpty {
                    let afterColon = line.firstIndex(of: ":").map { String(line[line.index(after: $0)...]).trimmingCharacters(in: .whitespaces) } ?? ""
                    if afterColon == "{}" || afterColon == "null" || afterColon == "~" {
                        mergedBody.append("hosts:")
                    } else {
                        mergedBody.append(line)
                    }
                    for h in overrideHosts {
                        mergedBody.append("  \(yamlQuote(h.domain)): \(yamlQuote(h.value))")
                    }
                    injectedHosts = true
                    inHostsBlock = true
                    continue
                }
            } else if inHostsBlock && !trimmed.isEmpty && !trimmed.hasPrefix("#") {
                if let colon = trimmed.firstIndex(of: ":") {
                    let existingDomain = String(trimmed[..<colon])
                        .trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                        .lowercased()
                    if overrideHostKeys.contains(existingDomain) {
                        continue
                    }
                }
            }

            mergedBody.append(line)
        }

        var extraHeaderBlocks: [String] = []
        if !hasTopLevelHosts && !overrideHosts.isEmpty {
            extraHeaderBlocks.append("hosts:")
            for h in overrideHosts {
                extraHeaderBlocks.append("  \(yamlQuote(h.domain)): \(yamlQuote(h.value))")
            }
            extraHeaderBlocks.append("")
        }
        if !hasTopLevelRules && !overrideRuleLines.isEmpty {
            mergedBody.append("rules:")
            for r in overrideRuleLines {
                mergedBody.append("  - \(yamlQuote(r))")
            }
            mergedBody.append("  - \"MATCH,DIRECT\"")
        }

        let hasDns = !controlled.contains("dns") && rawYaml.range(of: #"(?m)^dns:"#, options: .regularExpression) != nil
        let header = buildRuntimeHeaderYaml(
            logLevel: "info",
            options: options,
            dnsServers: ["223.5.5.5", "119.29.29.29", "8.8.8.8"],
            encryptedDns: [],
            fakeIpFilters: options.overrides.extraFakeIpFilters,
            includeDns: !hasDns,
            enableProcessMatch: options.processMatchEnabled
        )
        let extraPrefix = extraHeaderBlocks.isEmpty ? "" : extraHeaderBlocks.joined(separator: "\n") + "\n"
        return header + "\n" + extraPrefix + mergedBody.joined(separator: "\n")
    }

    private static func buildMihomoYaml(parsed: ParsedConfig, options: MacRuntimeConfigOptions) -> String {
        var lines: [String] = []
        let publicDns = parsed.general.dnsServers
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { addr in
                !addr.isEmpty &&
                addr.range(of: #"^(\d{1,3}\.){3}\d{1,3}$|^[0-9a-fA-F:]+:[0-9a-fA-F:]+$"#, options: .regularExpression) != nil &&
                (options.ipv6Enabled || !addr.contains(":")) &&
                !isPrivateLanIPv4(addr)
            }

        lines.append(buildRuntimeHeaderYaml(
            logLevel: parsed.general.logLevel,
            options: options,
            dnsServers: publicDns.isEmpty ? ["223.5.5.5", "119.29.29.29", "8.8.8.8"] : orderedUnique(publicDns),
            encryptedDns: parsed.general.encryptedDnsServers,
            fakeIpFilters: parsed.general.alwaysRealIp + options.overrides.extraFakeIpFilters,
            includeDns: true,
            enableProcessMatch: options.processMatchEnabled
        ))

        let overrideHosts = parseOverrideHosts(options.overrides.customHosts)
        var mergedHosts: [ParsedHost] = []
        var seenHostDomains = Set<String>()
        for h in (overrideHosts + parsed.hosts) {
            let key = h.domain.lowercased()
            if seenHostDomains.insert(key).inserted {
                mergedHosts.append(h)
            }
        }
        if !mergedHosts.isEmpty {
            lines.append("hosts:")
            for h in mergedHosts {
                lines.append("  \(yamlQuote(h.domain)): \(yamlQuote(h.value))")
            }
            lines.append("")
        }

        var proxyAliases: [String: String] = [:]
        var validProxies: [ParsedProxy] = []
        for p in parsed.proxies {
            switch p.type {
            case "direct": proxyAliases[p.name] = "DIRECT"
            case "reject", "reject-tinygif": proxyAliases[p.name] = "REJECT"
            case "reject-drop", "reject-no-drop": proxyAliases[p.name] = "REJECT-DROP"
            default: validProxies.append(p)
            }
        }

        var emittedProxyNames = Set<String>()
        var proxyBlocks: [String] = []
        for p in validProxies {
            if let block = convertProxyToYaml(p, wgSections: parsed.wireGuardSections) {
                proxyBlocks.append(block)
                emittedProxyNames.insert(p.name)
            }
        }
        if proxyBlocks.isEmpty {
            lines.append("proxies: []")
        } else {
            lines.append("proxies:")
            lines.append(contentsOf: proxyBlocks)
        }
        lines.append("")

        var proxyProviders: [(id: String, url: String, interval: Int)] = []
        var seenProviderIds = Set<String>()
        var groupToProvider: [String: String] = [:]
        for g in parsed.proxyGroups {
            if let url = g.policyPath, url.lowercased().hasPrefix("http") {
                let id = "pp_\(shortHash(url))"
                if !seenProviderIds.contains(id) {
                    seenProviderIds.insert(id)
                    proxyProviders.append((id, url, max(300, g.interval)))
                }
                groupToProvider[g.name] = id
            }
        }

        if !proxyProviders.isEmpty {
            lines.append("proxy-providers:")
            for pp in proxyProviders {
                lines.append("  \(pp.id):")
                lines.append("    type: http")
                lines.append("    url: \(yamlQuote(pp.url))")
                lines.append("    interval: \(pp.interval)")
                lines.append("    path: ./providers/\(pp.id).yaml")
                lines.append("    health-check:")
                lines.append("      enable: true")
                lines.append("      url: \(yamlQuote(parsed.general.proxyTestUrl))")
                lines.append("      interval: 600")
            }
            lines.append("")
        }

        let validGroupNames = Set(parsed.proxyGroups.map(\.name))
        let allValidTargets = emittedProxyNames.union(validGroupNames).union(builtinPolicies)

        lines.append("proxy-groups:")
        if parsed.proxyGroups.isEmpty {
            lines.append("  - name: Proxy")
            lines.append("    type: select")
            lines.append("    proxies:")
            for n in emittedProxyNames.sorted() {
                lines.append("      - \(yamlQuote(n))")
            }
            lines.append("      - DIRECT")
        } else {
            for g in parsed.proxyGroups {
                var resolved: [String] = []
                for m in g.proxies {
                    let mapped = proxyAliases[m] ?? normalizePolicyName(m)
                    if allValidTargets.contains(mapped) && mapped != g.name {
                        resolved.append(mapped)
                    }
                }
                for inc in g.includeOtherGroups {
                    if validGroupNames.contains(inc) && inc != g.name {
                        resolved.append(inc)
                    }
                }
                if g.includeAllProxies {
                    let allNames = validProxies.map(\.name).filter { emittedProxyNames.contains($0) }
                    if let regexStr = g.policyRegexFilter, !regexStr.isEmpty {
                        resolved.append(contentsOf: allNames.filter { $0.range(of: regexStr, options: .regularExpression) != nil })
                    } else {
                        resolved.append(contentsOf: allNames)
                    }
                }
                let uniqueMembers = orderedUnique(resolved)
                let providerId = groupToProvider[g.name]

                lines.append("  - name: \(yamlQuote(g.name))")
                lines.append("    type: \(g.type)")
                if g.hidden { lines.append("    hidden: true") }
                if let pid = providerId {
                    lines.append("    use:")
                    lines.append("      - \(pid)")
                }
                if !uniqueMembers.isEmpty {
                    lines.append("    proxies:")
                    for m in uniqueMembers {
                        lines.append("      - \(yamlQuote(m))")
                    }
                } else if providerId == nil {
                    lines.append("    proxies:")
                    lines.append("      - DIRECT")
                }
                if let filter = g.policyRegexFilter, !filter.isEmpty {
                    lines.append("    filter: \(yamlQuote(filter))")
                }
                if ["url-test", "fallback", "load-balance"].contains(g.type) {
                    lines.append("    url: \(yamlQuote(g.url))")
                    lines.append("    interval: \(max(60, g.interval))")
                    if g.type == "url-test" {
                        lines.append("    tolerance: \(g.tolerance)")
                    }
                }
            }
        }
        lines.append("")

        var ruleProviders: [(id: String, url: String, behavior: String)] = []
        var seenRuleProviders = Set<String>()
        var emittedRules: [String] = []
        let finalTargets = allValidTargets.union(["Proxy"])
        let firstGroupName = parsed.proxyGroups.first?.name ?? "DIRECT"

        func resolvePolicy(_ raw: String) -> String {
            let mapped = proxyAliases[raw] ?? normalizePolicyName(raw)
            return finalTargets.contains(mapped) ? mapped : firstGroupName
        }

        // Prepend user's persistent Local Override rules with highest priority
        emittedRules.append(contentsOf: emitOverrideRuleLines(options.overrides, resolvePolicy: resolvePolicy))

        var hasMatch = false
        for rule in parsed.rules {
            let policy = resolvePolicy(rule.policy)
            switch rule.type {
            case "MATCH", "FINAL":
                emittedRules.append("MATCH,\(policy)")
                hasMatch = true
            case "RULE-SET":
                if rule.matcher.caseInsensitiveCompare("LAN") == .orderedSame {
                    for cidr in ["10.0.0.0/8", "127.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "100.64.0.0/10", "224.0.0.0/4"] {
                        emittedRules.append("IP-CIDR,\(cidr),\(policy),no-resolve")
                    }
                } else if rule.matcher.lowercased().hasPrefix("http") {
                    let id = "rs_\(shortHash(rule.matcher))"
                    if !seenRuleProviders.contains(id) {
                        seenRuleProviders.insert(id)
                        ruleProviders.append((id, rule.matcher, "classical"))
                    }
                    let nrSuffix = rule.noResolve ? ",no-resolve" : ""
                    emittedRules.append("RULE-SET,\(id),\(policy)\(nrSuffix)")
                }
            case "DOMAIN-SET":
                if rule.matcher.lowercased().hasPrefix("http") {
                    let id = "ds_\(shortHash(rule.matcher))"
                    if !seenRuleProviders.contains(id) {
                        seenRuleProviders.insert(id)
                        ruleProviders.append((id, rule.matcher, "domain"))
                    }
                    let nrSuffix = rule.noResolve ? ",no-resolve" : ""
                    emittedRules.append("RULE-SET,\(id),\(policy)\(nrSuffix)")
                }
            case "AND", "OR", "NOT":
                if let expr = translateLogicalExpression(rule.matcher) {
                    emittedRules.append("\(rule.type),\(expr),\(policy)")
                }
            default:
                if let (t, p) = translateLeafRule(rule.type, rule.matcher) {
                    let supportsNoResolve = ["IP-CIDR", "IP-CIDR6", "GEOIP"].contains(t)
                    let suffix = (rule.noResolve && supportsNoResolve) ? ",no-resolve" : ""
                    emittedRules.append("\(t),\(p),\(policy)\(suffix)")
                }
            }
        }
        if !hasMatch {
            emittedRules.append("MATCH,\(firstGroupName)")
        }

        if !ruleProviders.isEmpty {
            lines.append("rule-providers:")
            for rp in ruleProviders {
                lines.append("  \(rp.id):")
                lines.append("    type: http")
                lines.append("    behavior: \(rp.behavior)")
                lines.append("    format: text")
                lines.append("    url: \(yamlQuote(rp.url))")
                lines.append("    path: ./rulesets/\(rp.id).list")
                lines.append("    interval: 86400")
            }
            lines.append("")
        }

        lines.append("rules:")
        for r in emittedRules {
            lines.append("  - \(yamlQuote(r))")
        }

        return lines.joined(separator: "\n") + "\n"
    }

    private static func buildRuntimeHeaderYaml(
        logLevel: String,
        options: MacRuntimeConfigOptions,
        dnsServers: [String],
        encryptedDns: [String],
        fakeIpFilters: [String],
        includeDns: Bool,
        enableProcessMatch: Bool
    ) -> String {
        var lines: [String] = [
            "mixed-port: \(options.mixedPort)",
            "allow-lan: \(options.allowLan ? "true" : "false")",
            "bind-address: \(options.allowLan ? "\"*\"" : "127.0.0.1")",
            "mode: \(options.outboundMode.apiValue)",
            "log-level: \(logLevel)",
            "ipv6: \(options.ipv6Enabled ? "true" : "false")",
            "unified-delay: true",
            "tcp-concurrent: true",
            // Smart find-process-mode: avoids per-request Darwin sysctl socket table scans unless needed (12x QPS & 7x lower RSS!).
            "find-process-mode: \(enableProcessMatch ? "strict" : "off")",
            "geodata-mode: false",
            "profile:",
            "  store-selected: true",
            "  store-fake-ip: true",
            "sniffer:",
            "  enable: true",
            "  parse-pure-ip: true",
            "  override-destination: true",
            "  sniff:",
            "    HTTP:",
            "      ports: [80, 8080-8880]",
            "      override-destination: true",
            "    TLS:",
            "      ports: [443, 8443]",
            "    QUIC:",
            "      ports: [443, 8443]",
            "  skip-domain:",
            "    - \"Mijia Cloud\"",
            "    - \"+.push.apple.com\"",
            "    - \"+.local\"",
            ""
        ]

        if includeDns {
            let safePublic = dnsServers.filter { options.ipv6Enabled || !$0.contains(":") }
            let fallbacks = safePublic.isEmpty ? ["223.5.5.5", "119.29.29.29", "8.8.8.8"] : safePublic
            let enhancedModeStr = (options.enhancedMode && options.fakeIpEnabled) ? "fake-ip" : "redir-host"

            lines.append("dns:")
            lines.append("  enable: true")
            lines.append("  ipv6: \(options.ipv6Enabled ? "true" : "false")")
            lines.append("  listen: 127.0.0.1:\(options.dnsPort)")
            lines.append("  enhanced-mode: \(enhancedModeStr)")
            lines.append("  fake-ip-range: 198.18.0.1/16")
            lines.append("  default-nameserver:")
            lines.append("    - system")
            for srv in fallbacks.prefix(2) {
                lines.append("    - \(yamlQuote(srv))")
            }
            lines.append("  nameserver:")
            for srv in orderedUnique(["system"] + encryptedDns + fallbacks) {
                lines.append("    - \(yamlQuote(srv))")
            }
            lines.append("  fake-ip-filter:")
            let defaultFilters = [
                "*.lan", "*.local", "*.localdomain", "localhost.ptlogin2.qq.com",
                "+.msftconnecttest.com", "+.msftncsi.com", "time.*.com", "ntp.*.com",
                "captive.apple.com", "+.push.apple.com", "mesu.apple.com", "swscan.apple.com"
            ]
            let cleanFakeIp = fakeIpFilters.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            for f in orderedUnique(defaultFilters + cleanFakeIp) {
                lines.append("    - \(yamlQuote(f))")
            }
            lines.append("")
        }

        if options.enhancedMode {
            lines.append("tun:")
            lines.append("  enable: true")
            lines.append("  stack: system")
            lines.append("  auto-route: true")
            lines.append("  auto-detect-interface: true")
            lines.append("  strict-route: \(options.tunStrictRoute ? "true" : "false")")
            lines.append("  mtu: 9000")
            lines.append("  dns-hijack:")
            lines.append("    - any:53")
            lines.append("    - tcp://any:53")
            lines.append("  route-exclude-address:")
            let defaultExcludes = [
                "192.168.0.0/16",
                "10.0.0.0/8",
                "172.16.0.0/12",
                "100.64.0.0/10",
                "169.254.0.0/16",
                "fe80::/10",
                "fc00::/7"
            ]
            let extraExcludes = options.overrides.extraRouteExcludes.compactMap { sanitizeCidr($0) }
            for cidr in orderedUnique(defaultExcludes + extraExcludes) {
                lines.append("    - \(cidr)")
            }
            lines.append("")
        } else {
            lines.append("tun:")
            lines.append("  enable: false")
            lines.append("")
        }

        return lines.joined(separator: "\n")
    }

    private static func convertProxyToYaml(_ p: ParsedProxy, wgSections: [String: WireGuardSection]) -> String? {
        var lines: [String] = []
        let params = p.params
        let udp = (params["udp-relay"]?.lowercased() ?? "true") == "true"
        let tfo = params["tfo"]?.lowercased() == "true"
        let skipCert = params["skip-cert-verify"]?.lowercased() == "true"

        switch p.type {
        case "ss":
            guard let cipher = params["encrypt-method"] else { return nil }
            lines.append("  - name: \(yamlQuote(p.name))")
            lines.append("    type: ss")
            lines.append("    server: \(yamlQuote(p.server))")
            lines.append("    port: \(p.port)")
            lines.append("    cipher: \(yamlQuote(cipher))")
            lines.append("    password: \(yamlQuote(params["password"] ?? ""))")
            lines.append("    udp: \(udp)")
            if tfo { lines.append("    tfo: true") }
            if let obfs = params["obfs"]?.lowercased(), obfs == "http" || obfs == "tls" {
                lines.append("    plugin: obfs")
                lines.append("    plugin-opts:")
                lines.append("      mode: \(obfs)")
                if let host = params["obfs-host"] { lines.append("      host: \(yamlQuote(host))") }
            } else if let stPass = params["shadow-tls-password"] {
                lines.append("    plugin: shadow-tls")
                lines.append("    plugin-opts:")
                lines.append("      password: \(yamlQuote(stPass))")
                if let sni = params["shadow-tls-sni"] { lines.append("      host: \(yamlQuote(sni))") }
                if let ver = Int(params["shadow-tls-version"] ?? "") { lines.append("      version: \(ver)") }
            }
        case "snell":
            guard let psk = params["psk"] else { return nil }
            let version = Int(params["version"] ?? "") ?? 4
            lines.append("  - name: \(yamlQuote(p.name))")
            lines.append("    type: snell")
            lines.append("    server: \(yamlQuote(p.server))")
            lines.append("    port: \(p.port)")
            lines.append("    psk: \(yamlQuote(psk))")
            lines.append("    version: \(version)")
            lines.append("    udp: \(udp)")
            if tfo { lines.append("    tfo: true") }
            if let obfs = params["obfs"]?.lowercased(), obfs == "http" || obfs == "tls" {
                lines.append("    obfs-opts:")
                lines.append("      mode: \(obfs)")
                if let host = params["obfs-host"] { lines.append("      host: \(yamlQuote(host))") }
            }
        case "trojan":
            guard let password = params["password"] else { return nil }
            lines.append("  - name: \(yamlQuote(p.name))")
            lines.append("    type: trojan")
            lines.append("    server: \(yamlQuote(p.server))")
            lines.append("    port: \(p.port)")
            lines.append("    password: \(yamlQuote(password))")
            lines.append("    udp: \(udp)")
            if tfo { lines.append("    tfo: true") }
            if let sni = params["sni"] { lines.append("    sni: \(yamlQuote(sni))") }
            if skipCert { lines.append("    skip-cert-verify: true") }
            if params["ws"]?.lowercased() == "true" {
                lines.append("    network: ws")
                lines.append("    ws-opts:")
                lines.append("      path: \(yamlQuote(params["ws-path"] ?? "/"))")
                appendWsHeaders(&lines, params["ws-headers"])
            }
        case "vmess":
            guard let uuid = params["username"] ?? params["uuid"] else { return nil }
            let cipher = params["encrypt-method"] ?? "auto"
            let aead = params["vmess-aead"]?.lowercased() != "false"
            lines.append("  - name: \(yamlQuote(p.name))")
            lines.append("    type: vmess")
            lines.append("    server: \(yamlQuote(p.server))")
            lines.append("    port: \(p.port)")
            lines.append("    uuid: \(yamlQuote(uuid))")
            lines.append("    alterId: \(aead ? 0 : 1)")
            lines.append("    cipher: \(yamlQuote(cipher))")
            lines.append("    udp: \(udp)")
            if params["tls"]?.lowercased() == "true" {
                lines.append("    tls: true")
                if let sni = params["sni"] { lines.append("    servername: \(yamlQuote(sni))") }
                if skipCert { lines.append("    skip-cert-verify: true") }
            }
            if params["ws"]?.lowercased() == "true" {
                lines.append("    network: ws")
                lines.append("    ws-opts:")
                lines.append("      path: \(yamlQuote(params["ws-path"] ?? "/"))")
                appendWsHeaders(&lines, params["ws-headers"])
            }
        case "vless":
            guard let uuid = params["username"] ?? params["uuid"] else { return nil }
            lines.append("  - name: \(yamlQuote(p.name))")
            lines.append("    type: vless")
            lines.append("    server: \(yamlQuote(p.server))")
            lines.append("    port: \(p.port)")
            lines.append("    uuid: \(yamlQuote(uuid))")
            lines.append("    udp: \(udp)")
            if tfo { lines.append("    tfo: true") }
            let realityPub = params["reality-public-key"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let isTls = params["tls"]?.lowercased() == "true" || !realityPub.isEmpty
            if isTls {
                lines.append("    tls: true")
                if let sni = params["sni"], !sni.isEmpty { lines.append("    servername: \(yamlQuote(sni))") }
                if skipCert { lines.append("    skip-cert-verify: true") }
                let fp = params["client-fingerprint"] ?? params["fingerprint"] ?? (realityPub.isEmpty ? nil : "chrome")
                if let fp, !fp.isEmpty {
                    lines.append("    client-fingerprint: \(yamlQuote(fp))")
                }
                if !realityPub.isEmpty {
                    lines.append("    reality-opts:")
                    lines.append("      public-key: \(yamlQuote(realityPub))")
                    if let sid = params["reality-short-id"], !sid.isEmpty {
                        lines.append("      short-id: \(yamlQuote(sid))")
                    }
                }
            }
            if let flow = params["flow"], !flow.isEmpty { lines.append("    flow: \(yamlQuote(flow))") }
            if params["ws"]?.lowercased() == "true" {
                lines.append("    network: ws")
                lines.append("    ws-opts:")
                lines.append("      path: \(yamlQuote(params["ws-path"] ?? "/"))")
                appendWsHeaders(&lines, params["ws-headers"])
            } else if let grpcSvc = params["grpc-service-name"], !grpcSvc.isEmpty {
                lines.append("    network: grpc")
                lines.append("    grpc-opts:")
                lines.append("      grpc-service-name: \(yamlQuote(grpcSvc))")
            }
        case "hysteria2":
            guard let password = params["password"] else { return nil }
            lines.append("  - name: \(yamlQuote(p.name))")
            lines.append("    type: hysteria2")
            lines.append("    server: \(yamlQuote(p.server))")
            lines.append("    port: \(p.port)")
            lines.append("    password: \(yamlQuote(password))")
            if let sni = params["sni"] { lines.append("    sni: \(yamlQuote(sni))") }
            if skipCert { lines.append("    skip-cert-verify: true") }
            if let down = params["download-bandwidth"] {
                let hasUnit = down.range(of: #"[a-zA-Z]"#, options: .regularExpression) != nil
                lines.append("    down: \(yamlQuote(hasUnit ? down : "\(down) Mbps"))")
            }
            if let obfs = params["obfs"] { lines.append("    obfs: \(yamlQuote(obfs))") }
            if let obfsPw = params["obfs-password"] { lines.append("    obfs-password: \(yamlQuote(obfsPw))") }
            if let ports = params["port-hopping"] { lines.append("    ports: \(yamlQuote(ports.replacingOccurrences(of: ";", with: ",")))") }
        case "tuic", "tuic-v5":
            lines.append("  - name: \(yamlQuote(p.name))")
            lines.append("    type: tuic")
            lines.append("    server: \(yamlQuote(p.server))")
            lines.append("    port: \(p.port)")
            if let tok = params["token"] {
                lines.append("    token: \(yamlQuote(tok))")
            } else {
                if let u = params["uuid"] { lines.append("    uuid: \(yamlQuote(u))") }
                if let pw = params["password"] { lines.append("    password: \(yamlQuote(pw))") }
            }
            if let sni = params["sni"] { lines.append("    sni: \(yamlQuote(sni))") }
            if skipCert { lines.append("    skip-cert-verify: true") }
            lines.append("    udp-relay-mode: native")
            lines.append("    congestion-controller: bbr")
        case "anytls":
            guard let password = params["password"] else { return nil }
            lines.append("  - name: \(yamlQuote(p.name))")
            lines.append("    type: anytls")
            lines.append("    server: \(yamlQuote(p.server))")
            lines.append("    port: \(p.port)")
            lines.append("    password: \(yamlQuote(password))")
            if let sni = params["sni"] { lines.append("    sni: \(yamlQuote(sni))") }
            if skipCert { lines.append("    skip-cert-verify: true") }
            lines.append("    udp: \(udp)")
        case "http", "https":
            lines.append("  - name: \(yamlQuote(p.name))")
            lines.append("    type: http")
            lines.append("    server: \(yamlQuote(p.server))")
            lines.append("    port: \(p.port)")
            if let u = params["username"] { lines.append("    username: \(yamlQuote(u))") }
            if let pw = params["password"] { lines.append("    password: \(yamlQuote(pw))") }
            if p.type == "https" || params["tls"]?.lowercased() == "true" {
                lines.append("    tls: true")
                if let sni = params["sni"] { lines.append("    sni: \(yamlQuote(sni))") }
                if skipCert { lines.append("    skip-cert-verify: true") }
            }
        case "socks5", "socks5-tls":
            lines.append("  - name: \(yamlQuote(p.name))")
            lines.append("    type: socks5")
            lines.append("    server: \(yamlQuote(p.server))")
            lines.append("    port: \(p.port)")
            if let u = params["username"] { lines.append("    username: \(yamlQuote(u))") }
            if let pw = params["password"] { lines.append("    password: \(yamlQuote(pw))") }
            lines.append("    udp: \(udp)")
            if p.type == "socks5-tls" || params["tls"]?.lowercased() == "true" {
                lines.append("    tls: true")
                if skipCert { lines.append("    skip-cert-verify: true") }
            }
        case "wireguard":
            guard let secName = params["section-name"], let wg = wgSections[secName],
                  !wg.peerEndpoint.isEmpty, !wg.privateKey.isEmpty, !wg.peerPublicKey.isEmpty,
                  let colonIdx = wg.peerEndpoint.lastIndex(of: ":"),
                  let port = Int(wg.peerEndpoint[wg.peerEndpoint.index(after: colonIdx)...]) else { return nil }
            let rawHost = String(wg.peerEndpoint[..<colonIdx]).trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
            lines.append("  - name: \(yamlQuote(p.name))")
            lines.append("    type: wireguard")
            lines.append("    server: \(yamlQuote(rawHost))")
            lines.append("    port: \(port)")
            lines.append("    ip: \(yamlQuote(wg.selfIp))")
            if !wg.selfIpV6.isEmpty { lines.append("    ipv6: \(yamlQuote(wg.selfIpV6))") }
            lines.append("    private-key: \(yamlQuote(wg.privateKey))")
            lines.append("    public-key: \(yamlQuote(wg.peerPublicKey))")
            if !wg.peerPresharedKey.isEmpty { lines.append("    pre-shared-key: \(yamlQuote(wg.peerPresharedKey))") }
            if !wg.peerReserved.isEmpty { lines.append("    reserved: [\(wg.peerReserved.map(String.init).joined(separator: ", "))]") }
            lines.append("    mtu: \(wg.mtu)")
            lines.append("    udp: true")
        default:
            return nil
        }

        // Chained / dialer-proxy support (e.g. airport node -> dedicated static residential/jump IP)
        if let dialer = (params["underlying-proxy"] ?? params["dialer-proxy"])?.trimmingCharacters(in: .whitespacesAndNewlines),
           !dialer.isEmpty {
            lines.append("    dialer-proxy: \(yamlQuote(dialer))")
        }

        return lines.joined(separator: "\n")
    }

    private static func appendWsHeaders(_ lines: inout [String], _ raw: String?) {
        guard let raw, !raw.isEmpty else { return }
        let pairs: [(String, String)] = raw.split(separator: "|").compactMap { sub in
            let entry = String(sub)
            guard let idx = entry.firstIndex(of: ":") else { return nil }
            let k = String(entry[..<idx]).trimmingCharacters(in: .whitespaces)
            let v = String(entry[entry.index(after: idx)...]).trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            return k.isEmpty ? nil : (k, v)
        }
        if !pairs.isEmpty {
            lines.append("      headers:")
            for (k, v) in pairs {
                lines.append("        \(yamlQuote(k)): \(yamlQuote(v))")
            }
        }
    }

    public static func matchDomainRule(rules: [ParsedRule], input: String) -> ParsedRule? {
        var target = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if target.hasPrefix("https://") { target.removeFirst("https://".count) }
        else if target.hasPrefix("http://") { target.removeFirst("http://".count) }
        if let slash = target.firstIndex(of: "/") { target = String(target[..<slash]) }
        if let at = target.lastIndex(of: "@") { target = String(target[target.index(after: at)...]) }
        if target.hasPrefix("[") {
            if let close = target.firstIndex(of: "]") {
                target = String(target[target.index(after: target.startIndex)..<close])
            }
        } else if let colon = target.firstIndex(of: ":") {
            target = String(target[..<colon])
        }
        if target.isEmpty { return nil }

        for r in rules {
            let m = r.matcher.lowercased()
            let matched: Bool
            switch r.type {
            case "DOMAIN":
                matched = target == m
            case "DOMAIN-SUFFIX":
                matched = target == m || target.hasSuffix(".\(m)")
            case "DOMAIN-KEYWORD":
                matched = target.contains(m)
            case "DOMAIN-REGEX":
                matched = target.range(of: r.matcher, options: [.regularExpression, .caseInsensitive]) != nil
            case "DOMAIN-WILDCARD":
                var pattern = "^"
                for ch in m {
                    if ch == "*" { pattern += ".*" }
                    else if ch == "?" { pattern += "." }
                    else { pattern += NSRegularExpression.escapedPattern(for: String(ch)) }
                }
                pattern += "$"
                matched = target.range(of: pattern, options: .regularExpression) != nil
            case "MATCH", "FINAL":
                matched = true
            default:
                matched = false
            }
            if matched { return r }
        }
        return nil
    }

    public static func isIPLiteral(_ raw: String) -> Bool {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("[") && s.hasSuffix("]") {
            s = String(s.dropFirst().dropLast())
        }
        guard !s.isEmpty else { return false }
        var addr4 = in_addr()
        if inet_pton(AF_INET, s, &addr4) == 1 { return true }
        var addr6 = in6_addr()
        if inet_pton(AF_INET6, s, &addr6) == 1 { return true }
        return false
    }

    /// Validates an IPv4/IPv6 CIDR (or bare IP, normalizing to `/32` or `/128`). Returns `nil` for invalid inputs.
    public static func sanitizeCidr(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { return nil }
        var ipStr = String(parts[0]).trimmingCharacters(in: .whitespaces)
        if ipStr.hasPrefix("[") && ipStr.hasSuffix("]") {
            ipStr = String(ipStr.dropFirst().dropLast())
        }
        var addr4 = in_addr()
        var addr6 = in6_addr()
        let isV4 = inet_pton(AF_INET, ipStr, &addr4) == 1
        let isV6 = !isV4 && inet_pton(AF_INET6, ipStr, &addr6) == 1
        guard isV4 || isV6 else { return nil }

        let maxPrefix = isV4 ? 32 : 128
        if parts.count == 1 {
            return "\(ipStr)/\(maxPrefix)"
        }
        guard let prefix = Int(parts[1]), (0...maxPrefix).contains(prefix) else { return nil }
        return "\(ipStr)/\(prefix)"
    }

    private static func normalizeCidr(_ value: String, isV6: Bool) -> String {
        let v = value.trimmingCharacters(in: .whitespaces)
        if v.contains("/") { return v }
        return (isV6 || v.contains(":")) ? "\(v)/128" : "\(v)/32"
    }

    private static func translateLeafRule(_ rawType: String, _ rawPayload: String) -> (String, String)? {
        let type = rawType.trimmingCharacters(in: .whitespaces).uppercased()
        let payload = rawPayload.trimmingCharacters(in: .whitespaces)
        guard !payload.isEmpty else { return nil }
        switch type {
        case "PROTOCOL", "NETWORK":
            let p = payload.uppercased()
            return (p == "TCP" || p == "UDP") ? ("NETWORK", p) : nil
        case "DEST-PORT", "DST-PORT": return ("DST-PORT", payload)
        case "SRC-PORT": return ("SRC-PORT", payload)
        case "IN-PORT": return ("IN-PORT", payload)
        case "SRC-IP", "SRC-IP-CIDR": return ("SRC-IP-CIDR", normalizeCidr(payload, isV6: payload.contains(":")))
        case "IP-CIDR": return ("IP-CIDR", normalizeCidr(payload, isV6: false))
        case "IP-CIDR6": return ("IP-CIDR6", normalizeCidr(payload, isV6: true))
        case "DOMAIN", "DOMAIN-SUFFIX", "DOMAIN-KEYWORD", "DOMAIN-REGEX", "DOMAIN-WILDCARD",
             "GEOIP", "GEOSITE", "PROCESS-NAME", "PROCESS-PATH", "UID", "DSCP":
            return (type, payload)
        default:
            return nil
        }
    }

    public static func translateLogicalExpression(_ expr: String) -> String? {
        let trimmed = expr.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("(") && trimmed.hasSuffix(")") else { return nil }
        let inner = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        guard !inner.isEmpty else { return nil }
        let clauses = splitCsvRespectingQuotes(inner)
        guard !clauses.isEmpty else { return nil }

        var translated: [String] = []
        for clause in clauses {
            let c = clause.trimmingCharacters(in: .whitespaces)
            guard c.hasPrefix("(") && c.hasSuffix(")") else { return nil }
            let body = String(c.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
            guard let comma = body.firstIndex(of: ",") else { return nil }
            let subType = String(body[..<comma]).trimmingCharacters(in: .whitespaces).uppercased()
            let subRest = String(body[body.index(after: comma)...]).trimmingCharacters(in: .whitespaces)
            if ["AND", "OR", "NOT"].contains(subType) {
                guard let nested = translateLogicalExpression(subRest) else { return nil }
                translated.append("(\(subType),\(nested))")
            } else {
                let subParts = splitCsvRespectingQuotes(subRest)
                guard let payload = subParts.first?.trimmingCharacters(in: .whitespaces),
                      let (mt, mp) = translateLeafRule(subType, payload),
                      supportedLeafRules.contains(mt) else { return nil }
                let noResolve = subParts.dropFirst().contains { $0.trimmingCharacters(in: .whitespaces).lowercased() == "no-resolve" }
                let supportsNoResolve = ["IP-CIDR", "IP-CIDR6", "GEOIP"].contains(mt)
                let suffix = (noResolve && supportsNoResolve) ? ",no-resolve" : ""
                translated.append("(\(mt),\(mp)\(suffix))")
            }
        }
        return "(\(translated.joined(separator: ",")))"
    }

    private static func normalizePolicyName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        switch trimmed.uppercased() {
        case "DIRECT": return "DIRECT"
        case "REJECT", "REJECT-TINYGIF": return "REJECT"
        case "REJECT-DROP", "REJECT-NO-DROP": return "REJECT-DROP"
        default: return trimmed
        }
    }

    private static func parseKeyValueParams(_ tokens: [String]) -> [String: String] {
        var map: [String: String] = [:]
        for tok in tokens {
            guard let eq = tok.firstIndex(of: "=") else { continue }
            let k = String(tok[..<eq]).trimmingCharacters(in: .whitespaces).lowercased()
            let v = String(tok[tok.index(after: eq)...]).trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            map[k] = v
        }
        return map
    }

    public static func splitCsvRespectingQuotes(_ input: String) -> [String] {
        var result: [String] = []
        var current = ""
        var inQuotes = false
        var parenDepth = 0
        for ch in input {
            if ch == "\"" {
                inQuotes.toggle()
                current.append(ch)
            } else if ch == "(" && !inQuotes {
                parenDepth += 1
                current.append(ch)
            } else if ch == ")" && !inQuotes {
                if parenDepth > 0 { parenDepth -= 1 }
                current.append(ch)
            } else if ch == "," && !inQuotes && parenDepth == 0 {
                result.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty {
            result.append(current.trimmingCharacters(in: .whitespaces))
        }
        return result
    }

    private static func stripInlineComment(_ line: String) -> String {
        var inQuotes = false
        var prevWasSpace = true
        for (idx, ch) in line.enumerated() {
            if ch == "\"" { inQuotes.toggle() }
            if !inQuotes && ch == "#" && prevWasSpace {
                let end = line.index(line.startIndex, offsetBy: idx)
                return String(line[..<end]).trimmingCharacters(in: .whitespaces)
            }
            prevWasSpace = ch.isWhitespace
        }
        return line.trimmingCharacters(in: .whitespaces)
    }

    private static func isPrivateLanIPv4(_ ip: String) -> Bool {
        ip.hasPrefix("192.168.") || ip.hasPrefix("10.") || ip.hasPrefix("127.") || ip.hasPrefix("169.254.") ||
        ip.range(of: #"^172\.(1[6-9]|2[0-9]|3[0-1])\."#, options: .regularExpression) != nil
    }

    private static func orderedUnique(_ items: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for item in items where seen.insert(item).inserted {
            out.append(item)
        }
        return out
    }

    private static func yamlQuote(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "")
        return "\"\(escaped)\""
    }

    private static func shortHash(_ value: String) -> String {
        let digest = SHA256.hash(data: Data(value.utf8))
        return digest.prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Subscription-Userinfo Header Parser

    /// Parses standard `Subscription-Userinfo: upload=...; download=...; total=...; expire=...` headers.
    public static func parseSubscriptionUserinfo(_ header: String?) -> SubscriptionUsage? {
        guard let header, !header.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        var upload: Int64 = 0
        var download: Int64 = 0
        var total: Int64 = 0
        var expire: Int64? = nil
        var foundAny = false

        for part in header.split(separator: ";") {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eq = trimmed.firstIndex(of: "=") else { continue }
            let key = String(trimmed[..<eq]).trimmingCharacters(in: .whitespaces).lowercased()
            let valStr = String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            let parsedNum: Int64? = Int64(valStr) ?? Double(valStr).flatMap { $0.isFinite ? Int64($0) : nil }
            guard let num = parsedNum, num >= 0 else { continue }
            switch key {
            case "upload": upload = num; foundAny = true
            case "download": download = num; foundAny = true
            case "total": total = num; foundAny = true
            case "expire": expire = num > 0 ? num : nil; foundAny = true
            default: break
            }
        }
        guard foundAny && (total > 0 || upload > 0 || download > 0 || expire != nil) else { return nil }
        return SubscriptionUsage(uploadBytes: upload, downloadBytes: download, totalBytes: total, expireTimestamp: expire)
    }

    // MARK: - Share URI & Base64 Node List Converter

    private static let shareSchemes = ["vless://", "vmess://", "trojan://", "ss://", "hysteria2://", "hy2://", "tuic://"]

    /// Converts single or multiple share URIs (or a Base64-encoded list of them) into a valid Clash/mihomo YAML
    /// profile ready for mihomo. Returns `nil` if input is already `.conf` / YAML or not share URIs.
    public static func parseShareUriLinesIfNeeded(_ rawContent: String) -> String? {
        let trimmed = rawContent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if isLikelyYaml(trimmed) { return nil }
        let lowerHead = trimmed.prefix(256).lowercased()
        if lowerHead.contains("[general]") || lowerHead.contains("[proxy]") || lowerHead.contains("#!managed-config") {
            return nil
        }

        let candidateText: String
        if hasShareSchemeLine(trimmed) {
            candidateText = trimmed
        } else if let decoded = decodeBase64Flexible(trimmed), hasShareSchemeLine(decoded) {
            candidateText = decoded
        } else {
            return nil
        }

        var parsedProxies: [ParsedProxy] = []
        var usedNames = Set<String>()
        for rawLine in candidateText.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, lineStartsWithShareScheme(line) else { continue }
            if var proxy = parseSingleShareUri(line) {
                var name = proxy.name.trimmingCharacters(in: .whitespacesAndNewlines)
                if name.isEmpty { name = "\(proxy.type.uppercased())-\(proxy.server)" }
                name = name.replacingOccurrences(of: "=", with: "-")
                    .replacingOccurrences(of: ",", with: " ")
                    .replacingOccurrences(of: "\n", with: " ")
                var unique = name
                var suffix = 2
                while !usedNames.insert(unique).inserted {
                    unique = "\(name) \(suffix)"
                    suffix += 1
                }
                proxy.name = unique
                parsedProxies.append(proxy)
            }
        }
        guard !parsedProxies.isEmpty else { return nil }

        // Build clean Clash/mihomo YAML directly so VLESS Reality / Hysteria2 / TUIC / VMess all preserve full fidelity!
        var lines: [String] = ["proxies:"]
        var validNames: [String] = []
        for p in parsedProxies {
            if let block = convertProxyToYaml(p, wgSections: [:]) {
                lines.append(block)
                validNames.append(p.name)
            }
        }
        guard !validNames.isEmpty else { return nil }

        lines.append("")
        lines.append("proxy-groups:")
        lines.append("  - name: \"🚀 节点选择\"")
        lines.append("    type: select")
        lines.append("    proxies:")
        if validNames.count > 1 {
            lines.append("      - \"♻️ 自动选择\"")
        }
        for n in validNames {
            lines.append("      - \(yamlQuote(n))")
        }
        lines.append("      - DIRECT")

        if validNames.count > 1 {
            lines.append("  - name: \"♻️ 自动选择\"")
            lines.append("    type: url-test")
            lines.append("    url: \"http://www.gstatic.com/generate_204\"")
            lines.append("    interval: 600")
            lines.append("    tolerance: 80")
            lines.append("    proxies:")
            for n in validNames {
                lines.append("      - \(yamlQuote(n))")
            }
        }

        lines.append("")
        lines.append("rules:")
        for r in [
            "IP-CIDR,10.0.0.0/8,DIRECT,no-resolve",
            "IP-CIDR,127.0.0.0/8,DIRECT,no-resolve",
            "IP-CIDR,172.16.0.0/12,DIRECT,no-resolve",
            "IP-CIDR,192.168.0.0/16,DIRECT,no-resolve",
            "IP-CIDR,100.64.0.0/10,DIRECT,no-resolve",
            "DOMAIN-SUFFIX,cn,DIRECT",
            "GEOIP,CN,DIRECT,no-resolve",
            "MATCH,🚀 节点选择"
        ] {
            lines.append("  - \(yamlQuote(r))")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func lineStartsWithShareScheme(_ line: String) -> Bool {
        let low = line.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return shareSchemes.contains { low.hasPrefix($0) }
    }

    private static func hasShareSchemeLine(_ text: String) -> Bool {
        text.components(separatedBy: .newlines).contains { lineStartsWithShareScheme($0) }
    }

    private static func decodeBase64Flexible(_ raw: String) -> String? {
        var cleaned = raw
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = cleaned.count % 4
        if rem > 0 { cleaned += String(repeating: "=", count: 4 - rem) }
        guard let data = Data(base64Encoded: cleaned),
              let str = String(data: data, encoding: .utf8) else { return nil }
        return str
    }

    private static func parseSingleShareUri(_ uri: String) -> ParsedProxy? {
        let lower = uri.lowercased()
        if lower.hasPrefix("vmess://") {
            return parseVmessUri(uri)
        }
        if lower.hasPrefix("ss://") {
            return parseShadowsocksUri(uri)
        }
        guard let comps = URLComponents(string: uri),
              let scheme = comps.scheme?.lowercased(),
              let host = comps.host, !host.isEmpty,
              let port = comps.port, (1...65535).contains(port) else { return nil }

        // URLComponents already percent-decodes fragment, user, password, and queryItems once.
        let name = (comps.fragment ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var q: [String: String] = [:]
        for item in comps.queryItems ?? [] {
            if let v = item.value { q[item.name.lowercased()] = v }
        }
        let user = comps.user ?? ""
        let pass = comps.password ?? ""
        let insecure = (q["insecure"] == "1" || q["allowinsecure"] == "1" || q["allowinsecure"]?.lowercased() == "true")

        switch scheme {
        case "vless":
            guard !user.isEmpty else { return nil }
            var params: [String: String] = ["uuid": user, "udp-relay": "true"]
            let sec = (q["security"] ?? "").lowercased()
            if sec == "tls" || sec == "reality" { params["tls"] = "true" }
            if let sni = q["sni"], !sni.isEmpty { params["sni"] = sni }
            if let fp = q["fp"], !fp.isEmpty { params["client-fingerprint"] = fp }
            if let pbk = q["pbk"], !pbk.isEmpty { params["reality-public-key"] = pbk }
            if let sid = q["sid"], !sid.isEmpty { params["reality-short-id"] = sid }
            if let flow = q["flow"], !flow.isEmpty { params["flow"] = flow }
            if insecure { params["skip-cert-verify"] = "true" }
            let netType = (q["type"] ?? "tcp").lowercased()
            if netType == "ws" {
                params["ws"] = "true"
                params["ws-path"] = q["path"] ?? "/"
                if let wsHost = q["host"], !wsHost.isEmpty { params["ws-headers"] = "Host:\(wsHost)" }
            } else if netType == "grpc", let svc = q["servicename"], !svc.isEmpty {
                params["grpc-service-name"] = svc
            }
            return ParsedProxy(name: name.isEmpty ? "VLESS-\(host)" : name, type: "vless", server: host, port: port, params: params)

        case "trojan":
            guard !user.isEmpty else { return nil }
            var params: [String: String] = ["password": user, "udp-relay": "true"]
            if let sni = q["sni"] ?? q["peer"], !sni.isEmpty { params["sni"] = sni }
            if insecure { params["skip-cert-verify"] = "true" }
            if (q["type"] ?? "").lowercased() == "ws" {
                params["ws"] = "true"
                params["ws-path"] = q["path"] ?? "/"
                if let wsHost = q["host"], !wsHost.isEmpty { params["ws-headers"] = "Host:\(wsHost)" }
            }
            return ParsedProxy(name: name.isEmpty ? "Trojan-\(host)" : name, type: "trojan", server: host, port: port, params: params)

        case "hysteria2", "hy2":
            let auth = pass.isEmpty ? user : "\(user):\(pass)"
            guard !auth.isEmpty else { return nil }
            var params: [String: String] = ["password": auth]
            if let sni = q["sni"], !sni.isEmpty { params["sni"] = sni }
            if insecure { params["skip-cert-verify"] = "true" }
            if let obfs = q["obfs"], !obfs.isEmpty, obfs.lowercased() != "none" { params["obfs"] = obfs }
            if let obfsPw = q["obfs-password"], !obfsPw.isEmpty { params["obfs-password"] = obfsPw }
            if let mport = q["mport"], !mport.isEmpty { params["port-hopping"] = mport }
            return ParsedProxy(name: name.isEmpty ? "Hy2-\(host)" : name, type: "hysteria2", server: host, port: port, params: params)

        case "tuic":
            var params: [String: String] = [:]
            if !user.isEmpty { params["uuid"] = user }
            if !pass.isEmpty { params["password"] = pass }
            if let sni = q["sni"], !sni.isEmpty { params["sni"] = sni }
            if insecure { params["skip-cert-verify"] = "true" }
            return ParsedProxy(name: name.isEmpty ? "TUIC-\(host)" : name, type: "tuic", server: host, port: port, params: params)

        default:
            return nil
        }
    }

    private static func parseVmessUri(_ uri: String) -> ParsedProxy? {
        let payload = String(uri.dropFirst("vmess://".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let decoded = decodeBase64Flexible(payload),
              let data = decoded.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let server = obj["add"] as? String, !server.isEmpty,
              let uuid = obj["id"] as? String, !uuid.isEmpty else { return nil }
        let port: Int
        if let p = obj["port"] as? Int { port = p }
        else if let ps = obj["port"] as? String, let p = Int(ps) { port = p }
        else { return nil }
        guard (1...65535).contains(port) else { return nil }

        let name = ((obj["ps"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var params: [String: String] = [
            "uuid": uuid,
            "encrypt-method": (obj["scy"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "auto",
            "udp-relay": "true"
        ]
        let aid = (obj["aid"] as? Int) ?? Int((obj["aid"] as? String) ?? "0") ?? 0
        if aid != 0 { params["vmess-aead"] = "false" }
        if ((obj["tls"] as? String) ?? "").lowercased() == "tls" {
            params["tls"] = "true"
            if let sni = (obj["sni"] as? String), !sni.isEmpty { params["sni"] = sni }
            else if let h = (obj["host"] as? String), !h.isEmpty { params["sni"] = h }
        }
        if ((obj["net"] as? String) ?? "").lowercased() == "ws" {
            params["ws"] = "true"
            params["ws-path"] = (obj["path"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "/"
            if let h = (obj["host"] as? String), !h.isEmpty { params["ws-headers"] = "Host:\(h)" }
        }
        return ParsedProxy(name: name.isEmpty ? "VMess-\(server)" : name, type: "vmess", server: server, port: port, params: params)
    }

    private static func parseShadowsocksUri(_ uri: String) -> ParsedProxy? {
        var rest = String(uri.dropFirst("ss://".count))
        var name = ""
        if let hashIdx = rest.firstIndex(of: "#") {
            name = String(rest[rest.index(after: hashIdx)...]).removingPercentEncoding ?? ""
            rest = String(rest[..<hashIdx])
        }
        if let qIdx = rest.firstIndex(of: "?") {
            rest = String(rest[..<qIdx])
        }
        let userInfo: String
        let hostPort: String
        if let atIdx = rest.lastIndex(of: "@") {
            let rawUser = String(rest[..<atIdx])
            hostPort = String(rest[rest.index(after: atIdx)...])
            userInfo = rawUser.contains(":") ? (rawUser.removingPercentEncoding ?? rawUser) : (decodeBase64Flexible(rawUser) ?? rawUser)
        } else if let decoded = decodeBase64Flexible(rest), let atIdx = decoded.lastIndex(of: "@") {
            userInfo = String(decoded[..<atIdx])
            hostPort = String(decoded[decoded.index(after: atIdx)...])
        } else {
            return nil
        }
        guard let colonAuth = userInfo.firstIndex(of: ":"),
              let colonHost = hostPort.lastIndex(of: ":") else { return nil }
        let cipher = String(userInfo[..<colonAuth])
        let password = String(userInfo[userInfo.index(after: colonAuth)...])
        let server = String(hostPort[..<colonHost]).trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
        guard !cipher.isEmpty, !server.isEmpty,
              let port = Int(hostPort[hostPort.index(after: colonHost)...]),
              (1...65535).contains(port) else { return nil }
        let params: [String: String] = ["encrypt-method": cipher, "password": password, "udp-relay": "true"]
        return ParsedProxy(name: name.isEmpty ? "SS-\(server)" : name, type: "ss", server: server, port: port, params: params)
    }

    public static let defaultConf = """
    [General]
    loglevel = notify
    ipv6 = false
    dns-server = 223.5.5.5, 119.29.29.29, 1.1.1.1
    skip-proxy = 127.0.0.1, 192.168.0.0/16, 10.0.0.0/8, 172.16.0.0/12, localhost, *.local
    proxy-test-url = http://www.gstatic.com/generate_204
    internet-test-url = http://connectivitycheck.platform.hicloud.com/generate_204
    test-timeout = 5

    [Proxy]
    Direct = direct
    Reject = reject

    [Proxy Group]
    🚀 节点选择 = select, ♻️ 自动选择, DIRECT
    ♻️ 自动选择 = url-test, DIRECT, url=http://www.gstatic.com/generate_204, interval=600, tolerance=80
    🌍 国际媒体 = select, 🚀 节点选择, DIRECT
    🍎 苹果服务 = select, DIRECT, 🚀 节点选择
    🐟 漏网之鱼 = select, 🚀 节点选择, DIRECT

    [Rule]
    # 局域网直连
    RULE-SET,LAN,DIRECT

    # 国内直连
    DOMAIN-SUFFIX,cn,DIRECT
    DOMAIN-SUFFIX,baidu.com,DIRECT
    DOMAIN-SUFFIX,qq.com,DIRECT
    DOMAIN-SUFFIX,weixin.qq.com,DIRECT
    DOMAIN-SUFFIX,bilibili.com,DIRECT
    DOMAIN-SUFFIX,taobao.com,DIRECT
    DOMAIN-SUFFIX,jd.com,DIRECT
    DOMAIN-SUFFIX,zhihu.com,DIRECT

    # 苹果服务
    DOMAIN-SUFFIX,apple.com,🍎 苹果服务
    DOMAIN-SUFFIX,icloud.com,🍎 苹果服务

    # 国际服务
    DOMAIN-SUFFIX,youtube.com,🌍 国际媒体
    DOMAIN-SUFFIX,googlevideo.com,🌍 国际媒体
    DOMAIN-SUFFIX,netflix.com,🌍 国际媒体
    DOMAIN-SUFFIX,spotify.com,🌍 国际媒体
    DOMAIN-SUFFIX,github.com,🚀 节点选择
    DOMAIN-SUFFIX,google.com,🚀 节点选择
    DOMAIN-SUFFIX,openai.com,🚀 节点选择
    DOMAIN-SUFFIX,anthropic.com,🚀 节点选择

    # 兜底规则
    FINAL,🐟 漏网之鱼
    """
}
