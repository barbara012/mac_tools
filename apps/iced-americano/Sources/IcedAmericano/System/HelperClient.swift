import AppKit
import CryptoKit
import Darwin
import Foundation
import IcedAmericanoCore

final class HelperClient: @unchecked Sendable {
    static let socketPath = "/var/run/iced-americano-helper.sock"
    static let installRoot = "/Library/Application Support/IcedAmericano"
    static let logRoot = "/Library/Logs/IcedAmericano"
    static let tokenPath = "/Library/Application Support/IcedAmericano/helper.token"
    static let plistPath = "/Library/LaunchDaemons/com.icedamericano.helper.plist"
    static let label = "com.icedamericano.helper"

    private struct HelperReq: Encodable {
        let token: String
        let cmd: String
        let homeDir: String?
        let configPath: String?
        let extCtl: String?
        let secret: String?
        let parentPid: Int?
    }

    private struct HelperResp: Decodable {
        let ok: Bool
        let error: String?
        let running: Bool?
        let pid: Int?
        let version: String?
        let coreVersion: String?
    }

    func queryStatus() -> HelperStatus {
        guard FileManager.default.fileExists(atPath: Self.socketPath),
              let resp = try? send(cmd: "status") else {
            return HelperStatus(installed: false)
        }
        return HelperStatus(
            installed: resp.ok,
            running: resp.running ?? false,
            version: resp.version ?? "",
            coreVersion: resp.coreVersion ?? "",
            pid: resp.pid ?? 0
        )
    }

    func startCore(homeDir: String, configPath: String, extCtl: String, secret: String, parentPid: Int = Int(getpid())) throws -> HelperStatus {
        let resp = try send(
            cmd: "start",
            homeDir: homeDir,
            configPath: configPath,
            extCtl: extCtl,
            secret: secret,
            parentPid: parentPid
        )
        guard resp.ok else {
            throw NSError(domain: "HelperClient", code: 1, userInfo: [NSLocalizedDescriptionKey: resp.error ?? "增强模式启动失败"])
        }
        return HelperStatus(
            installed: true,
            running: resp.running ?? true,
            version: resp.version ?? "",
            coreVersion: resp.coreVersion ?? "",
            pid: resp.pid ?? 0
        )
    }

    func flushCaches() {
        _ = try? send(cmd: "flush")
    }

    func stopCore() {
        _ = try? send(cmd: "stop")
    }

    /// Compares SHA-256 digests of bundled core/helper binaries against installed privileged copies.
    /// Returns `true` if the installed helper or core binary is out-of-date with the current app bundle.
    func needsBinaryUpgrade(bundledCoreURL: URL, bundledHelperURL: URL) -> Bool {
        let installedCore = URL(fileURLWithPath: Self.installRoot + "/bin/iced-americano-core")
        let installedHelper = URL(fileURLWithPath: Self.installRoot + "/bin/iced-americano-helper")
        guard let h1 = Self.sha256File(bundledCoreURL),
              let h2 = Self.sha256File(installedCore),
              let h3 = Self.sha256File(bundledHelperURL),
              let h4 = Self.sha256File(installedHelper) else {
            return true
        }
        return h1 != h2 || h3 != h4
    }

    private static func sha256File(_ url: URL) -> String? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = fh.readData(ofLength: 256 * 1024)
            if chunk.isEmpty { return false }
            hasher.update(data: chunk)
            return true
        }) {}
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Strict POSIX single-quote escaping preventing shell metacharacter / $(...) / backtick injection.
    private static func shellSingleQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    func installHelper(coreBinaryURL: URL, helperBinaryURL: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: coreBinaryURL.path),
              fm.fileExists(atPath: helperBinaryURL.path) else {
            throw NSError(domain: "HelperClient", code: 2, userInfo: [NSLocalizedDescriptionKey: "未找到内置核心组件，请重新打包应用"])
        }

        let uid = getuid()
        let gid = getgid()

        let plistContent = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(Self.label)</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(Self.installRoot)/bin/iced-americano-helper</string>
            </array>
            <key>RunAtLoad</key>
            <true/>
            <key>KeepAlive</key>
            <true/>
            <key>StandardOutPath</key>
            <string>\(Self.logRoot)/helper.log</string>
            <key>StandardErrorPath</key>
            <string>\(Self.logRoot)/helper.err</string>
        </dict>
        </plist>
        """

        // Stage plist inside an exclusive 0700 temp directory; token is generated directly by root with umask 077.
        let stageDir = fm.temporaryDirectory.appendingPathComponent("iced-americano-stage-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stageDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: stageDir) }

        let tempPlist = stageDir.appendingPathComponent("com.icedamericano.helper.plist")
        try plistContent.write(to: tempPlist, atomically: true, encoding: .utf8)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tempPlist.path)

        let qRoot = Self.shellSingleQuote(Self.installRoot)
        let qBin = Self.shellSingleQuote(Self.installRoot + "/bin")
        let qLogs = Self.shellSingleQuote(Self.logRoot)
        let qCoreSrc = Self.shellSingleQuote(coreBinaryURL.path)
        let qHelperSrc = Self.shellSingleQuote(helperBinaryURL.path)
        let qCoreDst = Self.shellSingleQuote(Self.installRoot + "/bin/iced-americano-core")
        let qHelperDst = Self.shellSingleQuote(Self.installRoot + "/bin/iced-americano-helper")
        let qToken = Self.shellSingleQuote(Self.tokenPath)
        let qUid = Self.shellSingleQuote(Self.installRoot + "/helper.uid")
        let qPlistSrc = Self.shellSingleQuote(tempPlist.path)
        let qPlistDst = Self.shellSingleQuote(Self.plistPath)
        let qService = Self.shellSingleQuote("system/" + Self.label)

        let shell = """
        set -e
        umask 077
        mkdir -p \(qBin) \(qLogs)
        chown root:wheel \(qRoot) \(qBin) \(qLogs)
        chmod 755 \(qRoot) \(qBin) \(qLogs)
        install -m 755 -o root -g wheel \(qCoreSrc) \(qCoreDst)
        install -m 755 -o root -g wheel \(qHelperSrc) \(qHelperDst)
        /usr/bin/openssl rand -hex 32 > \(qToken)
        chown \(uid):\(gid) \(qToken)
        chmod 600 \(qToken)
        printf '%s' '\(uid)' > \(qUid)
        chown root:wheel \(qUid)
        chmod 644 \(qUid)
        install -m 644 -o root -g wheel \(qPlistSrc) \(qPlistDst)
        /bin/launchctl bootout \(qService) 2>/dev/null || true
        /bin/launchctl bootstrap system \(qPlistDst)
        """

        try runAdminShellScript(shell)
    }

    func uninstallHelper() throws {
        stopCore()
        let qService = Self.shellSingleQuote("system/" + Self.label)
        let qPlist = Self.shellSingleQuote(Self.plistPath)
        let qSock = Self.shellSingleQuote(Self.socketPath)
        let qRoot = Self.shellSingleQuote(Self.installRoot)
        let qLogs = Self.shellSingleQuote(Self.logRoot)
        let shell = """
        set -e
        /bin/launchctl bootout \(qService) 2>/dev/null || true
        rm -f \(qPlist) \(qSock)
        rm -rf \(qRoot) \(qLogs)
        """
        try runAdminShellScript(shell)
    }

    private func runAdminShellScript(_ command: String) throws {
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges"
        var errDict: NSDictionary?
        guard let script = NSAppleScript(source: source) else {
            throw NSError(domain: "HelperClient", code: 3, userInfo: [NSLocalizedDescriptionKey: "无法创建系统授权脚本"])
        }
        _ = script.executeAndReturnError(&errDict)
        if let errDict {
            let msg = (errDict[NSAppleScript.errorMessage] as? String) ?? "用户取消授权或执行失败"
            throw NSError(domain: "HelperClient", code: 4, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    private func readToken() throws -> String {
        let raw = try String(contentsOfFile: Self.tokenPath, encoding: .utf8)
        let tok = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard tok.count >= 32 else {
            throw NSError(domain: "HelperClient", code: 5, userInfo: [NSLocalizedDescriptionKey: "助手凭据无效，请重新安装增强模式助手"])
        }
        return tok
    }

    private func send(
        cmd: String,
        homeDir: String? = nil,
        configPath: String? = nil,
        extCtl: String? = nil,
        secret: String? = nil,
        parentPid: Int? = nil
    ) throws -> HelperResp {
        let token = try readToken()
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw NSError(domain: "HelperClient", code: 6, userInfo: [NSLocalizedDescriptionKey: "socket 创建失败"])
        }
        defer { close(fd) }

        // Prevent SIGPIPE process crash if helper closes socket mid-write.
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var tv = timeval(tv_sec: 20, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        Self.socketPath.withCString { cstr in
            withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
                let raw = UnsafeMutableRawPointer(ptr).assumingMemoryBound(to: CChar.self)
                strlcpy(raw, cstr, maxLen)
            }
        }

        let connectRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                connect(fd, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connectRes == 0 else {
            throw NSError(domain: "HelperClient", code: 7, userInfo: [NSLocalizedDescriptionKey: "无法连接增强模式助手"])
        }

        let req = HelperReq(
            token: token,
            cmd: cmd,
            homeDir: homeDir,
            configPath: configPath,
            extCtl: extCtl,
            secret: secret,
            parentPid: parentPid
        )
        var payload = try JSONEncoder().encode(req)
        payload.append(0x0A)

        try payload.withUnsafeBytes { buf in
            guard let base = buf.baseAddress else { return }
            var sent = 0
            while sent < buf.count {
                let n = Darwin.write(fd, base.advanced(by: sent), buf.count - sent)
                if n > 0 {
                    sent += n
                } else if n < 0 && errno == EINTR {
                    continue
                } else {
                    throw NSError(domain: "HelperClient", code: 8, userInfo: [NSLocalizedDescriptionKey: "写入助手请求失败"])
                }
            }
        }

        var responseData = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        let maxResponseBytes = 64 * 1024
        while responseData.count < maxResponseBytes {
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n > 0 {
                responseData.append(contentsOf: chunk[0..<n])
                if responseData.contains(0x0A) { break }
            } else if n < 0 && errno == EINTR {
                continue
            } else {
                break
            }
        }

        return try JSONDecoder().decode(HelperResp.self, from: responseData)
    }

    static func randomHexToken(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let status = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        if status != errSecSuccess {
            var rng = SystemRandomNumberGenerator()
            for i in 0..<byteCount {
                bytes[i] = UInt8.random(in: 0...255, using: &rng)
            }
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}
