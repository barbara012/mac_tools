import Foundation
import Testing
@testable import IcedAmericanoCore

@Test func parsesConfAndGeneratesMacTunYaml() {
    let sample = """
    #!MANAGED-CONFIG https://example.com/sub.conf interval=3600
    [General]
    loglevel = notify
    dns-server = 223.5.5.5, 192.168.1.1, 8.8.8.8
    skip-proxy = 127.0.0.1, 192.168.0.0/16

    [Proxy]
    HK-01 = ss, hk.example.com, 443, encrypt-method=aes-256-gcm, password=secret, udp-relay=true
    JP-Snell = snell, jp.example.com, 443, psk=mypsk, version=4

    [Proxy Group]
    Proxies = select, HK-01, JP-Snell, DIRECT
    Auto = url-test, HK-01, JP-Snell, url=http://www.gstatic.com/generate_204, interval=300

    [Rule]
    DOMAIN-WILDCARD, *.openai.com, Proxies
    AND, ((PROTOCOL,UDP),(DEST-PORT,443)), REJECT
    RULE-SET, LAN, DIRECT
    FINAL, Proxies

    [Host]
    local.dev = 127.0.0.1
    """

    let parsed = ConfigParser.parse(sample)
    #expect(parsed.managedConfigUrl == "https://example.com/sub.conf")
    #expect(parsed.proxies.count == 2)
    #expect(parsed.proxyGroups.count == 2)
    #expect(parsed.hosts.count == 1)

    let yaml = ConfigParser.toMihomoYaml(sample, options: MacRuntimeConfigOptions(
        outboundMode: .rule,
        enhancedMode: true,
        mixedPort: 6152,
        allowLan: false,
        ipv6Enabled: false,
        fakeIpEnabled: true
    ))

    #expect(yaml.contains("mixed-port: 6152"))
    #expect(yaml.contains("find-process-mode: off"))
    #expect(yaml.contains("tcp-concurrent: true"))
    #expect(yaml.contains("stack: system"))
    #expect(yaml.contains("enhanced-mode: fake-ip"))
    #expect(yaml.contains("store-selected: true"))
    #expect(yaml.contains("100.64.0.0/10"))
    #expect(!yaml.contains("192.168.1.1"))
    #expect(yaml.contains("AND,((NETWORK,UDP),(DST-PORT,443)),REJECT"))

    // Verify processMatchEnabled explicitly switches find-process-mode to strict
    let yamlWithProc = ConfigParser.toMihomoYaml(sample, options: MacRuntimeConfigOptions(processMatchEnabled: true))
    #expect(yamlWithProc.contains("find-process-mode: strict"))

    let matched = ConfigParser.matchDomainRule(rules: parsed.rules, input: "https://api.openai.com/v1")
    #expect(matched?.policy == "Proxies")
    let miss = ConfigParser.matchDomainRule(rules: parsed.rules, input: "https://notopenai.com")
    #expect(miss?.type == "MATCH")
}

@Test func handlesClashYamlDuplicateKeysSS2022AndEdgeCases() {
    let rawYaml = """
    ---
    log-level: debug
    geodata-mode: true
    sniffer:
      enable: false
    profile:
      store-selected: false
    proxies:
      - name: HK-1
        type: ss
        server: hk.example.com
        port: 443
      - name: JP-1
        type: trojan
        server: jp.example.com
        port: 443
    proxy-groups:
      - name: MainProxy
        type: select
        proxies:
          - HK-1
          - JP-1
          - DIRECT
    rules:
      - DOMAIN-SUFFIX,example.com,MainProxy
      - MATCH,DIRECT
    ...
    """
    let parsed = ConfigParser.parse(rawYaml)
    #expect(parsed.isRawYaml == true)
    #expect(parsed.proxies.count == 2)
    #expect(parsed.proxyGroups.count == 1)
    #expect(parsed.proxyGroups.first?.name == "MainProxy")

    let converted = ConfigParser.toMihomoYaml(rawYaml, options: MacRuntimeConfigOptions(mixedPort: 6152))
    // Must not contain duplicate top-level log-level / sniffer / geodata-mode / profile or stray --- markers
    #expect(converted.components(separatedBy: "\nlog-level:").count == 2)
    #expect(converted.components(separatedBy: "\nsniffer:").count == 2)
    #expect(converted.components(separatedBy: "\nprofile:").count == 2)
    #expect(!converted.contains("\n---\n"))

    // SS-2022 Base64 password containing '=' padding + group member name containing '=' + RULE-SET no-resolve
    let ssConf = """
    [Proxy]
    HK 01 | 倍率=1.5x = ss, hk.example.com, 443, 2022-blake3-aes-128-gcm, aBcDeFgHiJkLmNoPqRsTuV==, udp-relay=true
    [Proxy Group]
    All = select, HK 01 | 倍率=1.5x, include-all-proxies=1, DIRECT
    [Rule]
    RULE-SET, https://example.com/cn-ip.list, DIRECT, no-resolve
    AND, ((PROTOCOL,UDP),(DEST-PORT,443)), REJECT, no-resolve
    FINAL, All
    """
    let ssYaml = ConfigParser.toMihomoYaml(ssConf, options: MacRuntimeConfigOptions())
    #expect(ssYaml.contains("cipher: \"2022-blake3-aes-128-gcm\""))
    #expect(ssYaml.contains("password: \"aBcDeFgHiJkLmNoPqRsTuV==\""))
    #expect(ssYaml.contains("HK 01 | 倍率=1.5x"))
    #expect(ssYaml.contains(",DIRECT,no-resolve"))
    #expect(ssYaml.contains("AND,((NETWORK,UDP),(DST-PORT,443)),REJECT"))
}

@Test func persistsSelectedPoliciesAcrossRestartsAndDecodesPartialSettings() throws {
    let tmpBase = FileManager.default.temporaryDirectory.appendingPathComponent("IcedAmericanoTest-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tmpBase) }

    // Simulate Session 1 saving choices for two separate profiles
    let store1 = ProfileStore(baseDir: tmpBase)
    store1.saveSelectedPolicy(profileId: "prof-a", groupName: "Proxies", proxyName: "JP")
    store1.saveSelectedPolicy(profileId: "prof-a", groupName: "Apple/iCloud", proxyName: "DIRECT")
    store1.saveSelectedPolicy(profileId: "prof-b", groupName: "Proxies", proxyName: "US")

    // Simulate cold relaunch with a fresh ProfileStore instance
    let store2 = ProfileStore(baseDir: tmpBase)
    let loadedA = store2.loadSelectedPolicies(for: "prof-a")
    let loadedB = store2.loadSelectedPolicies(for: "prof-b")
    #expect(loadedA["Proxies"] == "JP")
    #expect(loadedA["Apple/iCloud"] == "DIRECT")
    #expect(loadedB["Proxies"] == "US")

    // Deleting prof-a cleans up only prof-a
    store2.removeSelectedPolicies(for: "prof-a")
    #expect(store2.loadSelectedPolicies(for: "prof-a").isEmpty)
    #expect(store2.loadSelectedPolicies(for: "prof-b")["Proxies"] == "US")

    // Forward/backward-compatible AppSettings decoding from partial legacy JSON
    let partialJson = Data(#"{"activeProfileId":"flower-1","outboundMode":"GLOBAL"}"#.utf8)
    let decoded = try JSONDecoder().decode(AppSettings.self, from: partialJson)
    #expect(decoded.activeProfileId == "flower-1")
    #expect(decoded.outboundMode == .global)
    #expect(decoded.mixedPort == 6152)
    #expect(decoded.systemProxyEnabled == true)
    #expect(decoded.tunStrictRoute == false)
    #expect(decoded.autoUpdateSubscriptions == true)

    // Persistent LocalOverrideConfig round-trip
    let ov = LocalOverrideConfig(
        prependRules: ["DOMAIN-SUFFIX,corp.internal,DIRECT", "PROCESS-NAME,Docker,DIRECT"],
        customHosts: ["git.corp.internal = 10.0.1.8"],
        extraSkipProxy: ["*.corp.internal"],
        extraFakeIpFilters: ["*.corp.internal"],
        extraRouteExcludes: ["10.200.0.0/16"]
    )
    store1.saveLocalOverrides(ov)
    #expect(store2.loadLocalOverrides() == ov)
}

@Test func injectsLocalOverridesIntoConfAndRawYamlAndRespectsTunStrictRoute() {
    let overrides = LocalOverrideConfig(
        prependRules: [
            "DOMAIN-SUFFIX,corp.internal,DIRECT",
            "PROCESS-NAME,kubectl,DIRECT"
        ],
        customHosts: ["git.corp.internal = 10.0.0.9"],
        extraSkipProxy: ["*.corp.internal"],
        extraFakeIpFilters: ["*.corp.internal", "host.docker.internal"],
        extraRouteExcludes: ["10.200.0.0/16"]
    )

    // 1. Surge .conf path
    let conf = """
    [Proxy]
    HK = ss, hk.example.com, 443, encrypt-method=aes-256-gcm, password=secret
    [Proxy Group]
    Proxy = select, HK, DIRECT
    [Rule]
    DOMAIN-SUFFIX,openai.com,Proxy
    FINAL,Proxy
    """
    let confYaml = ConfigParser.toMihomoYaml(conf, options: MacRuntimeConfigOptions(
        enhancedMode: true,
        processMatchEnabled: true,
        tunStrictRoute: false,
        overrides: overrides
    ))
    #expect(confYaml.contains("strict-route: false"))
    #expect(confYaml.contains("- 10.200.0.0/16"))
    #expect(confYaml.contains("\"*.corp.internal\""))
    #expect(confYaml.contains("\"host.docker.internal\""))
    #expect(confYaml.contains("\"git.corp.internal\": \"10.0.0.9\""))
    // Override rule must appear BEFORE profile rule
    let idxOverride = confYaml.range(of: "DOMAIN-SUFFIX,corp.internal,DIRECT")?.lowerBound
    let idxBase = confYaml.range(of: "DOMAIN-SUFFIX,openai.com,Proxy")?.lowerBound
    #expect(idxOverride != nil && idxBase != nil && idxOverride! < idxBase!)

    // 2. Clash raw YAML path
    let rawYaml = """
    proxies:
      - name: HK
        type: ss
        server: hk.example.com
        port: 443
    proxy-groups:
      - name: Proxy
        type: select
        proxies: [HK, DIRECT]
    rules:
      - DOMAIN-SUFFIX,openai.com,Proxy
      - MATCH,Proxy
    """
    let mergedRaw = ConfigParser.toMihomoYaml(rawYaml, options: MacRuntimeConfigOptions(
        enhancedMode: true,
        tunStrictRoute: true,
        overrides: overrides
    ))
    #expect(mergedRaw.contains("strict-route: true"))
    #expect(mergedRaw.contains("\"git.corp.internal\": \"10.0.0.9\""))
    let rOv = mergedRaw.range(of: "DOMAIN-SUFFIX,corp.internal,DIRECT")?.lowerBound
    let rBase = mergedRaw.range(of: "DOMAIN-SUFFIX,openai.com,Proxy")?.lowerBound
    #expect(rOv != nil && rBase != nil && rOv! < rBase!)
}

@Test func convertsVlessRealityDialerProxyShareUrisAndSubscriptionUserinfo() {
    // 1. VLESS Reality + dialer-proxy (chained proxy) in Surge .conf
    let conf = """
    [Proxy]
    Jump-HK = ss, hk.example.com, 443, encrypt-method=aes-256-gcm, password=secret
    Static-US = vless, us.example.com, 443, uuid=11111111-2222-3333-4444-555555555555, tls=true, sni=www.microsoft.com, flow=xtls-rprx-vision, reality-public-key=PUBKEY123, reality-short-id=abcd, client-fingerprint=chrome, underlying-proxy=Jump-HK
    [Proxy Group]
    Proxy = select, Static-US, Jump-HK, DIRECT
    [Rule]
    FINAL, Proxy
    """
    let yaml = ConfigParser.toMihomoYaml(conf, options: MacRuntimeConfigOptions())
    #expect(yaml.contains("type: vless"))
    #expect(yaml.contains("client-fingerprint: \"chrome\""))
    #expect(yaml.contains("reality-opts:"))
    #expect(yaml.contains("public-key: \"PUBKEY123\""))
    #expect(yaml.contains("short-id: \"abcd\""))
    #expect(yaml.contains("dialer-proxy: \"Jump-HK\""))

    // 2. Single-node share URIs & Base64 subscription conversion
    let uris = """
    vless://11111111-2222-3333-4444-555555555555@vless.example.com:443?security=reality&sni=www.apple.com&fp=chrome&pbk=MYPUBKEY&sid=01ab&flow=xtls-rprx-vision#US-Reality
    hy2://mysecret@hy.example.com:8443?sni=hy.example.com&obfs=salamander&obfs-password=obfspw#JP-Hy2
    ss://YWVzLTI1Ni1nY206cGFzcw==@ss.example.com:8388#SG-SS
    """
    let converted = ConfigParser.parseShareUriLinesIfNeeded(uris)
    #expect(converted != nil)
    #expect(converted!.contains("name: \"US-Reality\""))
    #expect(converted!.contains("public-key: \"MYPUBKEY\""))
    #expect(converted!.contains("name: \"JP-Hy2\""))
    #expect(converted!.contains("type: hysteria2"))
    #expect(converted!.contains("name: \"SG-SS\""))
    #expect(converted!.contains("cipher: \"aes-256-gcm\""))

    // Base64-encoded share URI subscription
    let b64 = Data(uris.utf8).base64EncodedString()
    let fromB64 = ConfigParser.parseShareUriLinesIfNeeded(b64)
    #expect(fromB64 != nil)
    #expect(fromB64!.contains("US-Reality"))

    // 3. Subscription-Userinfo header parsing
    let usage = ConfigParser.parseSubscriptionUserinfo("upload=1073741824; download=2147483648; total=10737418240; expire=1893456000")
    #expect(usage != nil)
    #expect(usage?.usedBytes == 3221225472)
    #expect(usage?.totalBytes == 10737418240)
    #expect(usage?.expireTimestamp == 1893456000)
    #expect(abs((usage?.usedRatio ?? 0) - 0.3) < 0.001)
}

@Test func handlesRawYamlEmptyCollectionsDuplicateHostsCidrValidationAndShareUriEdgeCases() {
    // 1. Raw YAML with `rules: []`, `hosts: {}`, and duplicate overridden host + invalid CIDR in extraRouteExcludes
    let emptyYaml = """
    proxies:
      - name: HK
        type: ss
        server: hk.example.com
        port: 443
    hosts:
      git.corp.internal: 1.2.3.4
      keep.corp.internal: 10.0.0.2
    rules: []
    """
    let ov = LocalOverrideConfig(
        prependRules: ["DOMAIN-SUFFIX,corp.internal,DIRECT"],
        customHosts: ["git.corp.internal = 10.0.0.9"],
        extraRouteExcludes: ["10.200.0.1", "not-an-ip", "fd00::1/64", "bad: yaml: injection"]
    )
    let out = ConfigParser.toMihomoYaml(emptyYaml, options: MacRuntimeConfigOptions(
        enhancedMode: true,
        overrides: ov
    ))
    // `rules: []` must be rewritten to block sequence (never `rules: []\n  - ...`)
    #expect(!out.contains("rules: []"))
    #expect(out.contains("rules:\n  - \"DOMAIN-SUFFIX,corp.internal,DIRECT\""))
    // Duplicate host key from base YAML must be stripped so override wins with zero duplicate keys
    #expect(out.contains("\"git.corp.internal\": \"10.0.0.9\""))
    #expect(!out.contains("1.2.3.4"))
    #expect(out.contains("keep.corp.internal: 10.0.0.2"))
    // CIDR sanitization: bare IP normalized to /32, valid v6 preserved, invalid strings dropped
    #expect(out.contains("- 10.200.0.1/32"))
    #expect(out.contains("- fd00::1/64"))
    #expect(!out.contains("not-an-ip"))
    #expect(!out.contains("bad: yaml: injection"))

    // Also test `hosts: {}` rewriting
    let emptyHostsYaml = "proxies: []\nhosts: {}\nrules:\n  - MATCH,DIRECT\n"
    let outEmptyHosts = ConfigParser.toMihomoYaml(emptyHostsYaml, options: MacRuntimeConfigOptions(overrides: ov))
    #expect(!outEmptyHosts.contains("hosts: {}"))
    #expect(outEmptyHosts.contains("hosts:\n  \"git.corp.internal\": \"10.0.0.9\""))

    // 2. IP literal & CIDR helpers
    #expect(ConfigParser.isIPLiteral("10.0.0.5") == true)
    #expect(ConfigParser.isIPLiteral("::1") == true)
    #expect(ConfigParser.isIPLiteral("[2001:db8::1]") == true)
    #expect(ConfigParser.isIPLiteral("api.openai.com") == false)
    #expect(ConfigParser.sanitizeCidr("10.0.0.5") == "10.0.0.5/32")
    #expect(ConfigParser.sanitizeCidr("2001:db8::1") == "2001:db8::1/128")
    #expect(ConfigParser.sanitizeCidr("10.0.0.1/33") == nil)
    #expect(ConfigParser.sanitizeCidr("example.com") == nil)

    // 3. Share URI must not double-decode percent escapes and must not misclassify plain comments
    let uriWithPct = "trojan://pass%25word@tr.example.com:443?sni=tr.example.com#HK%20100%25"
    let parsedPct = ConfigParser.parseShareUriLinesIfNeeded(uriWithPct)
    #expect(parsedPct != nil)
    #expect(parsedPct!.contains("name: \"HK 100%\""))
    #expect(parsedPct!.contains("password: \"pass%word\""))

    let plainComment = "# See ss://docs for format\nsome random text\n"
    #expect(ConfigParser.parseShareUriLinesIfNeeded(plainComment) == nil)

    // 4. Calendar-day expiry formatter
    let fixedNow = Date(timeIntervalSince1970: 1_700_000_000)
    let plusThreeDays = Int64(fixedNow.timeIntervalSince1970) + 3 * 86400
    let minusOneDay = Int64(fixedNow.timeIntervalSince1970) - 86400
    #expect(Formatters.formatExpiry(plusThreeDays, now: fixedNow)?.contains("剩 3 天") == true)
    #expect(Formatters.formatExpiry(minusOneDay, now: fixedNow)?.contains("已到期") == true)
}
