import Foundation

public struct SquirrelOfficialRelease: Equatable, Codable, Sendable {
    public let tag: String
    public let version: String
    public let assetName: String
    public let downloadURL: String
    public let sizeBytes: Int64
    public let sha256: String?
    public let releaseURL: String
    public let publishedAt: String
    public let releaseNotes: String

    public init(
        tag: String,
        version: String,
        assetName: String,
        downloadURL: String,
        sizeBytes: Int64,
        sha256: String?,
        releaseURL: String,
        publishedAt: String,
        releaseNotes: String
    ) {
        self.tag = tag
        self.version = version
        self.assetName = assetName
        self.downloadURL = downloadURL
        self.sizeBytes = sizeBytes
        self.sha256 = sha256
        self.releaseURL = releaseURL
        self.publishedAt = publishedAt
        self.releaseNotes = releaseNotes
    }

    public var displayVersion: String {
        version.hasPrefix("v") || version.hasPrefix("V") ? version : "v\(version)"
    }
}

public enum SquirrelReleaseHelper {
    public static let repoSlug = "rime/squirrel"
    public static let latestAPIURL = URL(string: "https://api.github.com/repos/rime/squirrel/releases/latest")!
    public static let latestWebURL = URL(string: "https://github.com/rime/squirrel/releases/latest")!
    public static let allowedDownloadPrefix = "https://github.com/rime/squirrel/releases/download/"

    private struct GitHubReleaseDTO: Decodable {
        let tagName: String
        let htmlURL: String?
        let publishedAt: String?
        let body: String?
        let assets: [GitHubAssetDTO]?

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlURL = "html_url"
            case publishedAt = "published_at"
            case body
            case assets
        }
    }

    private struct GitHubAssetDTO: Decodable {
        let name: String
        let size: Int64?
        let digest: String?
        let browserDownloadURL: String

        enum CodingKeys: String, CodingKey {
            case name
            case size
            case digest
            case browserDownloadURL = "browser_download_url"
        }
    }

    /// Parses GitHub `/repos/rime/squirrel/releases/latest` JSON payload into a verified official release.
    public static func parseGitHubReleaseJSON(_ data: Data) -> SquirrelOfficialRelease? {
        guard let dto = try? JSONDecoder().decode(GitHubReleaseDTO.self, from: data) else {
            return nil
        }
        let tag = dto.tagName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty else { return nil }
        let version = normalizeVersion(tag)

        guard let pkgAsset = (dto.assets ?? []).first(where: { asset in
            asset.name.lowercased().hasSuffix(".pkg") && isValidOfficialPkgURL(asset.browserDownloadURL)
        }) else {
            return nil
        }

        let sha = extractSHA256Digest(pkgAsset.digest)
        let releaseURL = dto.htmlURL ?? "https://github.com/\(repoSlug)/releases/tag/\(tag)"
        return SquirrelOfficialRelease(
            tag: tag,
            version: version,
            assetName: pkgAsset.name,
            downloadURL: pkgAsset.browserDownloadURL,
            sizeBytes: pkgAsset.size ?? 0,
            sha256: sha,
            releaseURL: releaseURL,
            publishedAt: dto.publishedAt ?? "",
            releaseNotes: (dto.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    /// Fallback when GitHub REST API hits anonymous rate limit (HTTP 403/429):
    /// parses the redirected `https://github.com/rime/squirrel/releases/tag/<tag>` URL.
    public static func parseFallbackRedirectURL(_ finalURL: URL) -> SquirrelOfficialRelease? {
        guard finalURL.scheme?.lowercased() == "https",
              finalURL.host?.lowercased() == "github.com" else {
            return nil
        }
        let comps = finalURL.pathComponents.filter { $0 != "/" }
        // Expected: ["rime", "squirrel", "releases", "tag", "<tag>"]
        guard comps.count >= 5,
              comps[0].lowercased() == "rime",
              comps[1].lowercased() == "squirrel",
              comps[2].lowercased() == "releases",
              comps[3].lowercased() == "tag" else {
            return nil
        }
        let tag = comps[4].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty, !tag.contains(".."), !tag.contains("/") else { return nil }
        let version = normalizeVersion(tag)
        let assetName = "Squirrel-\(version).pkg"
        let downloadURL = "\(allowedDownloadPrefix)\(tag)/\(assetName)"
        guard isValidOfficialPkgURL(downloadURL) else { return nil }

        return SquirrelOfficialRelease(
            tag: tag,
            version: version,
            assetName: assetName,
            downloadURL: downloadURL,
            sizeBytes: 0,
            sha256: nil,
            releaseURL: finalURL.absoluteString,
            publishedAt: "",
            releaseNotes: ""
        )
    }

    public static func isValidOfficialPkgURL(_ raw: String) -> Bool {
        guard raw.hasPrefix(allowedDownloadPrefix),
              !raw.contains(".."),
              let url = URL(string: raw),
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "github.com",
              url.lastPathComponent.lowercased().hasSuffix(".pkg") else {
            return false
        }
        return true
    }

    public static func extractSHA256Digest(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasPrefix("sha256:") {
            s = String(s.dropFirst("sha256:".count))
        }
        guard s.count == 64 else { return nil }
        let isHex = s.unicodeScalars.allSatisfy { sc in
            (sc.value >= 0x30 && sc.value <= 0x39) || (sc.value >= 0x61 && sc.value <= 0x66)
        }
        return isHex ? s : nil
    }

    public static func normalizeVersion(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("v") || t.hasPrefix("V") {
            return String(t.dropFirst())
        }
        return t
    }

    public static func parseVersionComponents(_ raw: String) -> [Int] {
        let core = normalizeVersion(raw).split(separator: "-", maxSplits: 1).first.map(String.init) ?? ""
        return core.split(separator: ".").map { Int($0) ?? 0 }
    }

    public static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let a = parseVersionComponents(lhs)
        let b = parseVersionComponents(rhs)
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av < bv { return .orderedAscending }
            if av > bv { return .orderedDescending }
        }
        return .orderedSame
    }

    public static func isNewerVersion(local: String, remote: String) -> Bool {
        let cleanLocal = normalizeVersion(local)
        let cleanRemote = normalizeVersion(remote)
        guard !cleanRemote.isEmpty else { return false }
        guard !cleanLocal.isEmpty else { return true }
        return compareVersions(cleanRemote, cleanLocal) == .orderedDescending
    }

    public static func shellSingleQuote(_ value: String) -> String? {
        guard !value.contains("\0") else { return nil }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    public static func appleScriptEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    /// Builds a safe AppleScript command to install a verified official `.pkg` into `/`.
    public static func buildPkgInstallAppleScript(pkgPath: String) -> String? {
        guard pkgPath.lowercased().hasSuffix(".pkg"),
              !pkgPath.contains("\0"),
              let quoted = shellSingleQuote(pkgPath) else {
            return nil
        }
        let shellCmd = "/usr/sbin/installer -pkg \(quoted) -target /"
        return "do shell script \"\(appleScriptEscape(shellCmd))\" with administrator privileges"
    }

    /// Validates `pkgutil --check-signature` stdout for a trusted signed installer package.
    public static func isValidPkgSignatureOutput(_ output: String) -> Bool {
        let lower = output.lowercased()
        let signed = lower.contains("status: signed by a developer certificate")
            || lower.contains("status: signed by a certificate trusted")
        let bad = lower.contains("invalid") || lower.contains("expired") || lower.contains("revoked") || lower.contains("not signed")
        return signed && !bad
    }
}
