import Foundation
import IcedAmericanoCore

final class CoreApiClient: @unchecked Sendable {
    private let session: URLSession
    private let wsSession: URLSession
    private let externalSession: URLSession
    private let lock = NSLock()
    private var baseURLString: String = "http://127.0.0.1:19090"
    private var secret: String = ""

    init() {
        let noProxyDict: [AnyHashable: Any] = [
            kCFNetworkProxiesHTTPEnable as String: 0,
            kCFNetworkProxiesHTTPSEnable as String: 0,
            kCFNetworkProxiesSOCKSEnable as String: 0,
            kCFNetworkProxiesProxyAutoConfigEnable as String: 0,
            kCFNetworkProxiesProxyAutoDiscoveryEnable as String: 0
        ]

        let localCfg = URLSessionConfiguration.ephemeral
        localCfg.timeoutIntervalForRequest = 6
        localCfg.timeoutIntervalForResource = 12
        localCfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        localCfg.connectionProxyDictionary = noProxyDict
        self.session = URLSession(configuration: localCfg)

        // Dedicated long-lived WebSocket session (never killed every 10s by timeoutIntervalForResource!).
        let wsCfg = URLSessionConfiguration.ephemeral
        wsCfg.timeoutIntervalForRequest = 3600
        wsCfg.timeoutIntervalForResource = 60 * 60 * 24 * 365
        wsCfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        wsCfg.connectionProxyDictionary = noProxyDict
        self.wsSession = URLSession(configuration: wsCfg)

        let extCfg = URLSessionConfiguration.ephemeral
        extCfg.timeoutIntervalForRequest = 15
        extCfg.timeoutIntervalForResource = 25
        extCfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.externalSession = URLSession(configuration: extCfg)
    }

    func configure(hostPort: String, secret: String) {
        lock.lock()
        self.baseURLString = "http://\(hostPort)"
        self.secret = secret
        lock.unlock()
    }

    private func currentEndpoint() -> (String, String) {
        lock.lock()
        defer { lock.unlock() }
        return (baseURLString, secret)
    }

    private func makeRequest(_ path: String, method: String = "GET", body: Data? = nil, timeout: TimeInterval = 8) throws -> URLRequest {
        let (base, sec) = currentEndpoint()
        guard let url = URL(string: "\(base)\(path)") else {
            throw URLError(.badURL)
        }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        if !sec.isEmpty {
            req.setValue("Bearer \(sec)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return req
    }

    func makeWebSocket(_ path: String) -> URLSessionWebSocketTask? {
        let (base, sec) = currentEndpoint()
        let wsBase = base.replacingOccurrences(of: "http://", with: "ws://")
        let sep = path.contains("?") ? "&" : "?"
        let full = sec.isEmpty ? "\(wsBase)\(path)" : "\(wsBase)\(path)\(sep)token=\(sec)"
        guard let url = URL(string: full) else { return nil }
        return wsSession.webSocketTask(with: url)
    }

    func fetchVersion() async -> String? {
        guard let req = try? makeRequest("/version", timeout: 3),
              let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ver = obj["version"] as? String else { return nil }
        return ver
    }

    func fetchProxies() async throws -> ([ProxyGroupUI], [String: ProxyNodeUI]) {
        let req = try makeRequest("/proxies")
        let (data, resp) = try await session.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let proxiesObj = root["proxies"] as? [String: [String: Any]] else {
            throw URLError(.cannotParseResponse)
        }

        let groupTypes: Set<String> = ["selector", "urltest", "fallback", "loadbalance", "relay"]
        var groups: [ProxyGroupUI] = []
        var nodes: [String: ProxyNodeUI] = [:]

        for (name, item) in proxiesObj {
            let rawType = (item["type"] as? String) ?? ""
            let lowerType = rawType.lowercased()
            let history = item["history"] as? [[String: Any]]
            let lastDelay = history?.last?["delay"] as? Int
            let cleanDelay: Int? = (lastDelay != nil && lastDelay! > 0) ? lastDelay : nil

            nodes[name] = ProxyNodeUI(name: name, type: rawType, delayMs: cleanDelay)

            if groupTypes.contains(lowerType) && name != "GLOBAL" {
                let now = (item["now"] as? String) ?? ""
                let all = (item["all"] as? [String]) ?? []
                let hidden = (item["hidden"] as? Bool) ?? false
                groups.append(ProxyGroupUI(name: name, type: rawType, now: now, all: all, hidden: hidden))
            }
        }

        groups.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return (groups, nodes)
    }

    private static let pathSegmentAllowed: CharacterSet = {
        var set = CharacterSet.urlPathAllowed
        set.remove(charactersIn: "/?#%")
        return set
    }()

    func selectProxy(group: String, proxy: String) async throws {
        let encoded = group.addingPercentEncoding(withAllowedCharacters: Self.pathSegmentAllowed) ?? group
        let body = try JSONSerialization.data(withJSONObject: ["name": proxy])
        let req = try makeRequest("/proxies/\(encoded)", method: "PUT", body: body)
        let (_, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }

    func setOutboundMode(_ mode: OutboundMode) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["mode": mode.apiValue])
        let req = try makeRequest("/configs", method: "PATCH", body: body)
        let (_, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }

    func reloadConfig(path: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["path": path])
        let req = try makeRequest("/configs?force=true", method: "PUT", body: body, timeout: 12)
        let (_, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }

    private func makeQueryRequest(path: String, queryItems: [URLQueryItem], timeout: TimeInterval = 8) throws -> URLRequest {
        let (base, sec) = currentEndpoint()
        guard var comps = URLComponents(string: "\(base)\(path)") else {
            throw URLError(.badURL)
        }
        comps.queryItems = queryItems
        guard let url = comps.url else { throw URLError(.badURL) }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        if !sec.isEmpty {
            req.setValue("Bearer \(sec)", forHTTPHeaderField: "Authorization")
        }
        return req
    }

    func testProxyDelay(name: String, testUrl: String, timeoutMs: Int = 4500) async -> Int {
        let encName = name.addingPercentEncoding(withAllowedCharacters: Self.pathSegmentAllowed) ?? name
        guard let req = try? makeQueryRequest(
            path: "/proxies/\(encName)/delay",
            queryItems: [
                URLQueryItem(name: "timeout", value: String(timeoutMs)),
                URLQueryItem(name: "url", value: testUrl)
            ],
            timeout: 7
        ),
              let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let delay = obj["delay"] as? Int, delay > 0 else {
            return -1
        }
        return delay
    }

    func testGroupDelay(group: String, testUrl: String, timeoutMs: Int = 5000) async -> [String: Int]? {
        let encGroup = group.addingPercentEncoding(withAllowedCharacters: Self.pathSegmentAllowed) ?? group
        guard let req = try? makeQueryRequest(
            path: "/group/\(encGroup)/delay",
            queryItems: [
                URLQueryItem(name: "timeout", value: String(timeoutMs)),
                URLQueryItem(name: "url", value: testUrl)
            ],
            timeout: 10
        ),
              let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Int] else {
            return nil
        }
        return obj
    }

    func closeConnection(id: String) async {
        let encId = id.addingPercentEncoding(withAllowedCharacters: Self.pathSegmentAllowed) ?? id
        guard let req = try? makeRequest("/connections/\(encId)", method: "DELETE") else { return }
        _ = try? await session.data(for: req)
    }

    func closeAllConnections() async {
        guard let req = try? makeRequest("/connections", method: "DELETE") else { return }
        _ = try? await session.data(for: req)
    }

    func flushFakeIpAndDns() async {
        if let req = try? makeRequest("/cache/fakeip/flush", method: "POST") {
            _ = try? await session.data(for: req)
        }
    }

    func downloadSubscription(
        urlString: String,
        proxyPort: Int? = nil
    ) async throws -> (suggestedName: String?, content: String, usage: SubscriptionUsage?, usedProxyFallback: Bool) {
        guard let url = URL(string: urlString) else { throw URLError(.badURL) }

        do {
            let res = try await performSubscriptionFetch(url: url, session: externalSession)
            return (res.suggestedName, res.content, res.usage, false)
        } catch let directError {
            guard let proxyPort else { throw directError }
            let proxyCfg = URLSessionConfiguration.ephemeral
            proxyCfg.timeoutIntervalForRequest = 18
            proxyCfg.timeoutIntervalForResource = 30
            proxyCfg.requestCachePolicy = .reloadIgnoringLocalCacheData
            proxyCfg.connectionProxyDictionary = [
                kCFNetworkProxiesHTTPEnable as String: true,
                kCFNetworkProxiesHTTPProxy as String: "127.0.0.1",
                kCFNetworkProxiesHTTPPort as String: proxyPort,
                kCFNetworkProxiesHTTPSEnable as String: true,
                kCFNetworkProxiesHTTPSProxy as String: "127.0.0.1",
                kCFNetworkProxiesHTTPSPort as String: proxyPort
            ]
            let proxySession = URLSession(configuration: proxyCfg)
            defer { proxySession.invalidateAndCancel() }
            let res = try await performSubscriptionFetch(url: url, session: proxySession)
            return (res.suggestedName, res.content, res.usage, true)
        }
    }

    private func performSubscriptionFetch(
        url: URL,
        session fetchSession: URLSession
    ) async throws -> (suggestedName: String?, content: String, usage: SubscriptionUsage?) {
        var req = URLRequest(url: url, timeoutInterval: 20)
        // Standard compatible UA so subscription providers deliver .conf format cleanly
        req.setValue("Surge/6.0 IcedAmericano/1.1", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await fetchSession.data(for: req)
        guard data.count <= 16 * 1024 * 1024 else {
            throw NSError(domain: "Subscription", code: 413, userInfo: [NSLocalizedDescriptionKey: "订阅文件超过 16 MB 限制"])
        }
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        guard let rawText = String(data: data, encoding: .utf8), !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw URLError(.cannotDecodeContentData)
        }

        let normalized = ConfigParser.parseShareUriLinesIfNeeded(rawText) ?? rawText

        var suggested: String?
        if let disp = http.value(forHTTPHeaderField: "Content-Disposition") {
            if let range = disp.range(of: #"filename\*=UTF-8''([^;]+)"#, options: .regularExpression) {
                let raw = String(disp[range]).replacingOccurrences(of: "filename*=UTF-8''", with: "")
                suggested = raw.removingPercentEncoding
            } else if let range = disp.range(of: #"filename="?([^";]+)"?"#, options: .regularExpression) {
                let raw = String(disp[range]).replacingOccurrences(of: "filename=", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                suggested = raw
            }
        }

        let userInfoHeader = http.value(forHTTPHeaderField: "Subscription-Userinfo")
            ?? http.value(forHTTPHeaderField: "subscription-userinfo")
        let usage = ConfigParser.parseSubscriptionUserinfo(userInfoHeader)
        return (suggested, normalized, usage)
    }

    func runDiagnostics(proxyPort: Int?) async -> DiagnosticResult {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 5
        cfg.timeoutIntervalForResource = 6
        if let port = proxyPort {
            cfg.connectionProxyDictionary = [
                kCFNetworkProxiesHTTPEnable as String: true,
                kCFNetworkProxiesHTTPProxy as String: "127.0.0.1",
                kCFNetworkProxiesHTTPPort as String: port,
                kCFNetworkProxiesHTTPSEnable as String: true,
                kCFNetworkProxiesHTTPSProxy as String: "127.0.0.1",
                kCFNetworkProxiesHTTPSPort as String: port
            ]
        }
        let diagSession = URLSession(configuration: cfg)
        defer { diagSession.invalidateAndCancel() }

        async let ipInfo = fetchExitIP(session: diagSession)
        async let apple = probeLatency(session: diagSession, url: "http://captive.apple.com/hotspot-detect.html")
        async let google = probeLatency(session: diagSession, url: "http://www.gstatic.com/generate_204")
        async let github = probeLatency(session: diagSession, url: "https://github.com/robots.txt")
        async let cloudflare = probeLatency(session: diagSession, url: "https://cp.cloudflare.com/generate_204")
        async let baidu = probeLatency(session: diagSession, url: "http://www.baidu.com/favicon.ico")

        let (ip, region) = await ipInfo
        var res = DiagnosticResult()
        res.exitIp = ip
        res.exitRegion = region
        res.appleLatencyMs = await apple
        res.googleLatencyMs = await google
        res.githubLatencyMs = await github
        res.cloudflareLatencyMs = await cloudflare
        res.baiduLatencyMs = await baidu
        res.isRunning = false
        return res
    }

    private func probeLatency(session: URLSession, url: String) async -> Int {
        guard let u = URL(string: url) else { return -1 }
        var req = URLRequest(url: u, timeoutInterval: 4.5)
        req.httpMethod = "HEAD"
        let t0 = ContinuousClock.now
        do {
            let (_, resp) = try await session.data(for: req)
            guard (resp as? HTTPURLResponse) != nil else { return -1 }
            let dur = t0.duration(to: .now)
            let ms = Int(dur.components.seconds * 1000) + Int(dur.components.attoseconds / 1_000_000_000_000_000)
            return max(1, ms)
        } catch {
            return -1
        }
    }

    private func fetchExitIP(session: URLSession) async -> (String, String) {
        if let u = URL(string: "https://api.ip.sb/geoip"),
           let (data, resp) = try? await session.data(from: u),
           (resp as? HTTPURLResponse)?.statusCode == 200,
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let ip = obj["ip"] as? String {
            let country = (obj["country"] as? String) ?? ""
            let city = (obj["city"] as? String) ?? ""
            let region = [country, city].filter { !$0.isEmpty }.joined(separator: " · ")
            return (ip, region.isEmpty ? "--" : region)
        }
        if let u = URL(string: "https://ipwho.is/"),
           let (data, resp) = try? await session.data(from: u),
           (resp as? HTTPURLResponse)?.statusCode == 200,
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let ip = obj["ip"] as? String {
            let country = (obj["country"] as? String) ?? ""
            let city = (obj["city"] as? String) ?? ""
            let region = [country, city].filter { !$0.isEmpty }.joined(separator: " · ")
            return (ip, region.isEmpty ? "--" : region)
        }
        return ("--", "--")
    }
}
