import AppKit
import Foundation

/// Scans installed macOS applications across standard directories (including nested `.localized` folders)
/// as well as currently running regular GUI applications.
enum AppScanner {
    private static let popularChatBundleIDs: Set<String> = [
        "ru.keepcoder.Telegram",
        "org.telegram.desktop",
        "com.tencent.qq",
        "com.tencent.xinWeChat",
        "com.tencent.WeWorkMac",
        "com.alibaba.DingTalkMac",
        "com.electron.lark",
        "com.bytedance.feishu",
        "com.tinyspeck.slackmacgap",
        "com.hnc.Discord",
        "net.whatsapp.WhatsApp",
        "desktop.WhatsApp",
        "org.whispersystems.signal-desktop",
        "com.apple.MobileSMS",
        "com.apple.mail",
        "com.microsoft.teams2",
        "com.microsoft.teams",
        "us.zoom.xos",
        "com.tencent.meeting",
        "im.riot.app",
        "jp.naver.line.mac",
        "com.facebook.archon",
        "com.openai.chat",
        "com.anthropic.claudefordesktop"
    ]

    static func scanInstalledApps() -> [DiscoveredApp] {
        let fm = FileManager.default
        let selfBundleID = Bundle.main.bundleIdentifier ?? "com.chatdeck.app"

        let runningBundleIDs = Set(
            NSWorkspace.shared.runningApplications
                .filter { $0.activationPolicy == .regular && !$0.isTerminated }
                .compactMap(\.bundleIdentifier)
        )

        var seen: [String: DiscoveredApp] = [:]

        let searchRoots: [URL] = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        ]

        for root in searchRoots {
            collectAppBundles(in: root, depth: 0, maxDepth: 2, runningBundleIDs: runningBundleIDs, selfBundleID: selfBundleID, seen: &seen)
        }

        // Also include any running regular GUI apps located outside standard directories
        for running in NSWorkspace.shared.runningApplications where running.activationPolicy == .regular && !running.isTerminated {
            guard let bundleID = running.bundleIdentifier,
                  bundleID != selfBundleID,
                  seen[bundleID] == nil,
                  let url = running.bundleURL else { continue }
            let name = running.localizedName ?? url.deletingPathExtension().lastPathComponent
            seen[bundleID] = DiscoveredApp(
                bundleIdentifier: bundleID,
                displayName: name,
                appURL: url,
                isPopularChat: popularChatBundleIDs.contains(bundleID),
                isRunning: true
            )
        }

        return seen.values.sorted { lhs, rhs in
            if lhs.isPopularChat != rhs.isPopularChat {
                return lhs.isPopularChat
            }
            if lhs.isRunning != rhs.isRunning {
                return lhs.isRunning
            }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }

    private static func collectAppBundles(
        in directory: URL,
        depth: Int,
        maxDepth: Int,
        runningBundleIDs: Set<String>,
        selfBundleID: String,
        seen: inout [String: DiscoveredApp]
    ) {
        guard depth <= maxDepth else { return }
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        for url in contents {
            let ext = url.pathExtension.lowercased()
            if ext == "app" {
                guard let bundle = Bundle(url: url),
                      let bundleID = bundle.bundleIdentifier,
                      bundleID != selfBundleID,
                      seen[bundleID] == nil else {
                    continue
                }
                let displayName = localizedDisplayName(for: url, bundle: bundle)
                seen[bundleID] = DiscoveredApp(
                    bundleIdentifier: bundleID,
                    displayName: displayName,
                    appURL: url,
                    isPopularChat: popularChatBundleIDs.contains(bundleID),
                    isRunning: runningBundleIDs.contains(bundleID)
                )
            } else if depth < maxDepth {
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                    // Traverse folders such as Telegram.localized, Utilities, Setapp, etc.
                    collectAppBundles(
                        in: url,
                        depth: depth + 1,
                        maxDepth: maxDepth,
                        runningBundleIDs: runningBundleIDs,
                        selfBundleID: selfBundleID,
                        seen: &seen
                    )
                }
            }
        }
    }

    static func localizedDisplayName(for appURL: URL, bundle: Bundle? = nil) -> String {
        let fmName = FileManager.default.displayName(atPath: appURL.path)
        let cleaned = fmName.hasSuffix(".app") ? String(fmName.dropLast(4)) : fmName
        if !cleaned.isEmpty {
            return cleaned
        }
        let b = bundle ?? Bundle(url: appURL)
        if let name = b?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, !name.isEmpty {
            return name
        }
        if let name = b?.object(forInfoDictionaryKey: "CFBundleName") as? String, !name.isEmpty {
            return name
        }
        return appURL.deletingPathExtension().lastPathComponent
    }
}
