import Darwin
import Foundation

struct ProxyServiceBackup: Codable, Sendable {
    var service: String
    var httpEnabled: Bool
    var httpHost: String
    var httpPort: Int
    var httpsEnabled: Bool
    var httpsHost: String
    var httpsPort: Int
    var socksEnabled: Bool
    var socksHost: String
    var socksPort: Int
    var bypassDomains: [String]
}

final class SystemProxyManager: @unchecked Sendable {
    private let backupURL: URL
    private let lock = NSLock()
    private(set) var activeServices: [String] = []

    init(supportDir: URL) {
        self.backupURL = supportDir.appendingPathComponent("system_proxy_backup.json")
    }

    func recoverIfNeeded() {
        if FileManager.default.fileExists(atPath: backupURL.path) {
            disableSystemProxy()
        }
    }

    @discardableResult
    func enableSystemProxy(port: Int, bypassDomains: [String]) -> [String] {
        lock.lock()
        defer { lock.unlock() }

        let services = listActiveHardwareServices()

        // Incrementally merge newly discovered active hardware services into backupURL so switching
        // from Wi-Fi to Ethernet mid-session NEVER orphans the new interface's proxy on stop!
        var existingBackups: [ProxyServiceBackup] = []
        if let data = try? Data(contentsOf: backupURL),
           let decoded = try? JSONDecoder().decode([ProxyServiceBackup].self, from: data) {
            existingBackups = decoded
        }
        let backedUpNames = Set(existingBackups.map(\.service))
        var addedAny = false
        for svc in services where !backedUpNames.contains(svc) {
            existingBackups.append(snapshotService(svc))
            addedAny = true
        }
        if addedAny || !FileManager.default.fileExists(atPath: backupURL.path) {
            if let data = try? JSONEncoder().encode(existingBackups) {
                try? data.write(to: backupURL, options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backupURL.path)
            }
        }

        let defaultBypass = [
            "127.0.0.1", "localhost", "*.local", "10.0.0.0/8", "172.16.0.0/12",
            "192.168.0.0/16", "169.254.0.0/16", "100.64.0.0/10", "fe80::/10", "::1"
        ]
        var mergedBypass: [String] = []
        var seen = Set<String>()
        for d in (defaultBypass + bypassDomains) {
            let clean = d.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty && seen.insert(clean).inserted {
                mergedBypass.append(clean)
            }
        }

        let portStr = String(port)
        // Execute serially so networksetup never hits macOS SCPreferencesLock contention!
        // With only 1-2 active hardware interfaces, 4 calls take ~90ms total and run off-UI-path.
        for svc in services {
            let batches: [[String]] = [
                ["-setwebproxy", svc, "127.0.0.1", portStr],
                ["-setsecurewebproxy", svc, "127.0.0.1", portStr],
                ["-setsocksfirewallproxy", svc, "127.0.0.1", portStr],
                ["-setproxybypassdomains", svc] + mergedBypass
            ]
            for args in batches {
                _ = Self.runNetworkSetup(args)
            }
        }

        activeServices = services
        return services
    }

    func disableSystemProxy() {
        lock.lock()
        defer { lock.unlock() }

        var allOk = true
        var handledServices = Set<String>()

        if let data = try? Data(contentsOf: backupURL),
           let backups = try? JSONDecoder().decode([ProxyServiceBackup].self, from: data),
           !backups.isEmpty {
            for b in backups {
                handledServices.insert(b.service)
                var cmds: [[String]] = []
                if b.httpEnabled && !b.httpHost.isEmpty && b.httpPort > 0 && b.httpHost != "127.0.0.1" {
                    cmds.append(["-setwebproxy", b.service, b.httpHost, String(b.httpPort)])
                } else {
                    cmds.append(["-setwebproxystate", b.service, "off"])
                }
                if b.httpsEnabled && !b.httpsHost.isEmpty && b.httpsPort > 0 && b.httpsHost != "127.0.0.1" {
                    cmds.append(["-setsecurewebproxy", b.service, b.httpsHost, String(b.httpsPort)])
                } else {
                    cmds.append(["-setsecurewebproxystate", b.service, "off"])
                }
                if b.socksEnabled && !b.socksHost.isEmpty && b.socksPort > 0 && b.socksHost != "127.0.0.1" {
                    cmds.append(["-setsocksfirewallproxy", b.service, b.socksHost, String(b.socksPort)])
                } else {
                    cmds.append(["-setsocksfirewallproxystate", b.service, "off"])
                }
                if b.bypassDomains.isEmpty {
                    cmds.append(["-setproxybypassdomains", b.service, "Empty"])
                } else {
                    cmds.append(["-setproxybypassdomains", b.service] + b.bypassDomains)
                }
                for args in cmds {
                    let res = Self.runNetworkSetup(args)
                    if res.status != 0 { allOk = false }
                }
            }
        }

        // Also ensure any currently active hardware service not present in backup is cleanly disabled.
        for svc in listActiveHardwareServices() where !handledServices.contains(svc) {
            for flag in ["-setwebproxystate", "-setsecurewebproxystate", "-setsocksfirewallproxystate"] {
                let res = Self.runNetworkSetup([flag, svc, "off"])
                if res.status != 0 { allOk = false }
            }
        }

        if allOk {
            try? FileManager.default.removeItem(at: backupURL)
        }
        activeServices = []
    }

    /// Returns only currently active real hardware network services (e.g. Wi-Fi / Ethernet with an IP),
    /// skipping virtual VPN/proxy interfaces and disconnected USB adapters!
    func listActiveHardwareServices() -> [String] {
        let out = Self.runNetworkSetup(["-listnetworkserviceorder"]).stdout
        let activeIfaces = Self.activeIPv4InterfaceNames()
        let ignored = [
            "bluetooth", "thunderbolt bridge", "vpn", "wireguard", "tailscale",
            "utun", "surge", "clash", "mihomo", "stash", "loon", "shadowrocket",
            "cdc device", "iphone usb", "ipad", "zerotier"
        ]

        var allHardware: [(service: String, device: String)] = []
        var pendingService: String?
        for rawLine in out.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("(Hardware Port:"), let svc = pendingService {
                if let devRange = line.range(of: "Device: ") {
                    let dev = String(line[devRange.upperBound...])
                        .replacingOccurrences(of: ")", with: "")
                        .trimmingCharacters(in: .whitespaces)
                    let low = svc.lowercased()
                    if !dev.isEmpty && !ignored.contains(where: { low.contains($0) }) {
                        allHardware.append((svc, dev))
                    }
                }
                pendingService = nil
            } else if line.hasPrefix("(*)") {
                pendingService = nil
            } else if line.hasPrefix("(") {
                if let closeParen = line.firstIndex(of: ")") {
                    let rest = String(line[line.index(after: closeParen)...]).trimmingCharacters(in: .whitespaces)
                    if !rest.isEmpty {
                        pendingService = rest
                    }
                }
            }
        }

        let liveOnly = allHardware.filter { activeIfaces.contains($0.device) }.map(\.service)
        if !liveOnly.isEmpty {
            return liveOnly
        }
        let fallback = allHardware.map(\.service)
        return fallback.isEmpty ? ["Wi-Fi"] : Array(fallback.prefix(2))
    }

    private static func parseProxy(_ args: [String]) -> (Bool, String, Int) {
        let out = runNetworkSetup(args).stdout
        var enabled = false
        var host = ""
        var port = 0
        for line in out.components(separatedBy: .newlines) {
            if line.hasPrefix("Enabled:") {
                enabled = line.lowercased().contains("yes")
            } else if line.hasPrefix("Server:") {
                host = line.replacingOccurrences(of: "Server:", with: "").trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("Port:") {
                port = Int(line.replacingOccurrences(of: "Port:", with: "").trimmingCharacters(in: .whitespaces)) ?? 0
            }
        }
        return (enabled, host, port)
    }

    private func snapshotService(_ service: String) -> ProxyServiceBackup {
        // Read-only queries are safe to run in parallel (no SCPreferencesLock write contention).
        let group = DispatchGroup()
        let queue = DispatchQueue(label: "com.icedamericano.sysproxy.snap", attributes: .concurrent)
        final class Box<T>: @unchecked Sendable { var value: T; init(_ v: T) { value = v } }
        let hBox = Box<(Bool, String, Int)>((false, "", 0))
        let sBox = Box<(Bool, String, Int)>((false, "", 0))
        let kBox = Box<(Bool, String, Int)>((false, "", 0))
        let bBox = Box<[String]>([])

        group.enter(); queue.async { hBox.value = Self.parseProxy(["-getwebproxy", service]); group.leave() }
        group.enter(); queue.async { sBox.value = Self.parseProxy(["-getsecurewebproxy", service]); group.leave() }
        group.enter(); queue.async { kBox.value = Self.parseProxy(["-getsocksfirewallproxy", service]); group.leave() }
        group.enter(); queue.async {
            let bypassOut = Self.runNetworkSetup(["-getproxybypassdomains", service]).stdout
            bBox.value = bypassOut
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && !$0.lowercased().contains("there aren't any") }
            group.leave()
        }
        group.wait()

        return ProxyServiceBackup(
            service: service,
            httpEnabled: hBox.value.0, httpHost: hBox.value.1, httpPort: hBox.value.2,
            httpsEnabled: sBox.value.0, httpsHost: sBox.value.1, httpsPort: sBox.value.2,
            socksEnabled: kBox.value.0, socksHost: kBox.value.1, socksPort: kBox.value.2,
            bypassDomains: bBox.value
        )
    }

    @discardableResult
    private static func runNetworkSetup(_ args: [String]) -> (stdout: String, status: Int32) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
        proc.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["LC_ALL"] = "C"
        proc.environment = env
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            // Read pipe to EOF BEFORE waitUntilExit to eliminate 64KB pipe buffer deadlock!
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            return (String(data: data, encoding: .utf8) ?? "", proc.terminationStatus)
        } catch {
            return ("", -1)
        }
    }

    private static func activeIPv4InterfaceNames() -> Set<String> {
        var result = Set<String>()
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return result }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = ptr {
            defer { ptr = cur.pointee.ifa_next }
            let flags = Int32(cur.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_RUNNING) != 0, (flags & IFF_LOOPBACK) == 0 else { continue }
            guard let addr = cur.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: cur.pointee.ifa_name)
            if name.hasPrefix("en") {
                result.insert(name)
            }
        }
        return result
    }

    static func localLANIPAddress() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var fallback: String?
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = ptr {
            defer { ptr = cur.pointee.ifa_next }
            let flags = Int32(cur.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else { continue }
            guard let addr = cur.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: cur.pointee.ifa_name)
            guard name.hasPrefix("en") else { continue }

            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let bytes = host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                let ip = String(decoding: bytes, as: UTF8.self)
                if !ip.hasPrefix("169.254.") {
                    if name == "en0" { return ip }
                    fallback = fallback ?? ip
                }
            }
        }
        return fallback
    }
}
