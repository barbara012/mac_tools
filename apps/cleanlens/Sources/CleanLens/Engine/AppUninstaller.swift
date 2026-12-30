import AppKit
import Carbon
import Darwin
import Foundation
import Security

/// Comprehensive macOS App Uninstaller & 18+ Directory Associated Artifact Discovery Engine.
/// Uses strict token-boundary matching + sibling-app ownership exclusion to prevent false positives.
struct AppUninstaller: Sendable {
    private static let protectedBundlePrefixes: [String] = [
        "com.apple.",
        "com.cleanlens."
    ]

    static let genericStopTokens: Set<String> = [
        "app", "apps", "mac", "macos", "osx", "desktop", "client", "helper",
        "agent", "daemon", "service", "updater", "update", "launcher", "installer",
        "player", "viewer", "editor", "studio", "pro", "lite", "free", "plus",
        "tool", "tools", "utility", "utilities", "manager", "monitor", "sync",
        "cloud", "drive", "mail", "chat", "music", "video", "photo", "photos",
        "notes", "browser", "reader", "writer", "office", "home", "system",
        "com", "org", "net", "io", "dev", "cn", "co", "ai", "me", "inc", "ltd", "llc"
    ]

    // MARK: - Discover Installed Third-Party Apps (Bounded Multi-Core)

    func scanInstalledApps() async -> [InstalledAppItem] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let appDirs = [
            URL(fileURLWithPath: "/Applications"),
            home.appendingPathComponent("Applications"),
            URL(fileURLWithPath: "/Library/Input Methods"),
            home.appendingPathComponent("Library/Input Methods")
        ]

        var candidateURLs: [URL] = []
        for dir in appDirs {
            guard let contents = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for item in contents {
                if FastDiskSizer.isSymbolicLink(path: item.path) { continue }
                if item.pathExtension.lowercased() == "app" {
                    candidateURLs.append(item)
                } else if FastDiskSizer.isRealDirectory(path: item.path) {
                    // Check one level deep (e.g. /Applications/Utilities, vendor folders)
                    if let subItems = try? fm.contentsOfDirectory(
                        at: item,
                        includingPropertiesForKeys: [.isSymbolicLinkKey],
                        options: [.skipsHiddenFiles]
                    ) {
                        for sub in subItems where sub.pathExtension.lowercased() == "app" {
                            if FastDiskSizer.isSymbolicLink(path: sub.path) { continue }
                            candidateURLs.append(sub)
                        }
                    }
                }
            }
        }

        let runningBundleIDs = Set(
            NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier?.lowercased() }
        )
        let runningBundlePaths = Set(
            NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.standardizedFileURL.path }
        )

        let maxConcurrency = max(4, min(8, ProcessInfo.processInfo.activeProcessorCount - 2))
        var nextIndex = 0

        return await withTaskGroup(of: InstalledAppItem?.self) { group in
            func enqueueOne() {
                guard nextIndex < candidateURLs.count, !Task.isCancelled else { return }
                let appURL = candidateURLs[nextIndex]
                nextIndex += 1
                group.addTask(priority: .userInitiated) {
                    Self.inspectAppBundle(
                        at: appURL,
                        runningBundleIDs: runningBundleIDs,
                        runningBundlePaths: runningBundlePaths
                    )
                }
            }

            for _ in 0..<min(maxConcurrency, candidateURLs.count) {
                enqueueOne()
            }

            var apps: [InstalledAppItem] = []
            for await app in group {
                if let a = app { apps.append(a) }
                enqueueOne()
            }
            return apps.sorted { $0.appSizeBytes > $1.appSizeBytes }
        }
    }

    private static func inspectAppBundle(
        at appURL: URL,
        runningBundleIDs: Set<String>,
        runningBundlePaths: Set<String>
    ) -> InstalledAppItem? {
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        let plist = NSDictionary(contentsOf: plistURL)
        let bundleID = (plist?["CFBundleIdentifier"] as? String) ?? ""
        let lowerID = bundleID.lowercased()

        // Never list protected Apple system apps or CleanLens itself
        if protectedBundlePrefixes.contains(where: { lowerID.hasPrefix($0) }) {
            return nil
        }

        let bundle = Bundle(url: appURL)
        let displayName = (bundle?.localizedInfoDictionary?["CFBundleDisplayName"] as? String)
            ?? (bundle?.localizedInfoDictionary?["CFBundleName"] as? String)
            ?? (plist?["CFBundleDisplayName"] as? String)
            ?? (plist?["CFBundleName"] as? String)
            ?? appURL.deletingPathExtension().lastPathComponent
        let version = (plist?["CFBundleShortVersionString"] as? String)
            ?? (plist?["CFBundleVersion"] as? String)
            ?? ""

        let sizeStats = FastDiskSizer.measure(url: appURL)
        let teamID = readCodeSigningTeamID(at: appURL)
        let lastUsed = (try? appURL.resourceValues(forKeys: [.contentAccessDateKey, .contentModificationDateKey]))
            .flatMap { $0.contentAccessDate ?? $0.contentModificationDate }

        let stdPath = appURL.standardizedFileURL.path
        let isRunning = (!lowerID.isEmpty && runningBundleIDs.contains(lowerID))
            || runningBundlePaths.contains(stdPath)
            || !runningPIDsInsideApp(appPath: stdPath).isEmpty

        let bundleArtifact = AppArtifact(
            id: "bundle:\(stdPath)",
            name: appURL.lastPathComponent,
            path: stdPath,
            kind: .appBundle,
            sizeBytes: sizeStats.bytes,
            isSelected: true
        )

        return InstalledAppItem(
            id: stdPath,
            name: displayName,
            bundleID: bundleID,
            version: version,
            appPath: stdPath,
            appSizeBytes: sizeStats.bytes,
            teamID: teamID,
            lastUsedDate: lastUsed,
            isRunning: isRunning,
            artifacts: [bundleArtifact],
            isScanningArtifacts: false
        )
    }

    private static func readCodeSigningTeamID(at appURL: URL) -> String? {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(appURL as CFURL, [], &staticCode) == errSecSuccess,
              let code = staticCode else {
            return nil
        }
        var infoCF: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &infoCF) == errSecSuccess,
              let info = infoCF as? [String: Any] else {
            return nil
        }
        return info[kSecCodeInfoTeamIdentifier as String] as? String
    }

    // MARK: - Deep Associated Artifact Discovery Across 20+ macOS Directories

    func findAllArtifacts(
        for app: InstalledAppItem,
        otherInstalledApps: [InstalledAppItem] = []
    ) async -> [AppArtifact] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser

        var found: [AppArtifact] = [
            AppArtifact(
                id: "bundle:\(app.appPath)",
                name: app.url.lastPathComponent,
                path: app.appPath,
                kind: .appBundle,
                sizeBytes: app.appSizeBytes,
                isSelected: true
            )
        ]

        let siblingBundleIDs = Set(
            otherInstalledApps
                .filter { $0.id != app.id }
                .map { $0.bundleID.lowercased() }
                .filter { !$0.isEmpty && $0 != app.bundleID.lowercased() }
        )
        let hasSameTeamSibling: Bool = {
            guard let tid = app.teamID?.lowercased(), !tid.isEmpty else { return false }
            return otherInstalledApps.contains { $0.id != app.id && $0.teamID?.lowercased() == tid }
        }()

        let matchRules = MatchRules(
            app: app,
            otherInstalledBundleIDs: siblingBundleIDs,
            hasSameTeamSibling: hasSameTeamSibling
        )
        var seenPaths: Set<String> = [app.appPath]

        let locations: [(dir: URL, kind: AppArtifactKind, allowPrefixMatch: Bool)] = [
            // User Library locations
            (home.appendingPathComponent("Library/Application Support"), .appSupport, false),
            (home.appendingPathComponent("Library/Caches"), .caches, true),
            (home.appendingPathComponent("Library/Caches/SentryCrash"), .caches, false),
            (home.appendingPathComponent("Library/HTTPStorages"), .caches, true),
            (home.appendingPathComponent("Library/WebKit"), .caches, true),
            (home.appendingPathComponent("Library/Cookies"), .caches, true),
            (home.appendingPathComponent("Library/Preferences"), .preferences, true),
            (home.appendingPathComponent("Library/Preferences/ByHost"), .preferences, true),
            (home.appendingPathComponent("Library/Containers"), .containers, true),
            (home.appendingPathComponent("Library/Group Containers"), .containers, false),
            (home.appendingPathComponent("Library/Application Scripts"), .containers, true),
            (home.appendingPathComponent("Library/LaunchAgents"), .launchAgents, true),
            (home.appendingPathComponent("Library/Saved Application State"), .logsAndState, true),
            (home.appendingPathComponent("Library/Logs"), .logsAndState, false),
            (home.appendingPathComponent("Library/Application Support/CrashReporter"), .logsAndState, true),
            (home.appendingPathComponent("Library/PreferencePanes"), .plugins, false),
            (home.appendingPathComponent("Library/QuickLook"), .plugins, false),
            (home.appendingPathComponent("Library/Services"), .plugins, false),
            (home.appendingPathComponent("Library/Internet Plug-Ins"), .plugins, false),
            // System-wide /Library locations
            (URL(fileURLWithPath: "/Library/Application Support"), .appSupport, false),
            (URL(fileURLWithPath: "/Library/Caches"), .caches, true),
            (URL(fileURLWithPath: "/Library/Preferences"), .preferences, true),
            (URL(fileURLWithPath: "/Library/LaunchAgents"), .launchAgents, true),
            (URL(fileURLWithPath: "/Library/LaunchDaemons"), .launchAgents, true)
        ]

        var matchedCandidates: [(url: URL, kind: AppArtifactKind, defaultSelected: Bool)] = []

        for loc in locations {
            guard let children = try? fm.contentsOfDirectory(
                at: loc.dir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }

            let isGroupContainers = loc.dir.lastPathComponent == "Group Containers"

            for child in children {
                let stdPath = child.standardizedFileURL.path
                if seenPaths.contains(stdPath) { continue }
                // Skip symlinks pointing to shared targets (except LaunchAgents which may be symlinks)
                if loc.kind != .launchAgents && FastDiskSizer.isSymbolicLink(path: stdPath) {
                    continue
                }
                let entryName = child.lastPathComponent

                let matched: Bool
                var defaultSelected = true
                if isGroupContainers {
                    matched = matchRules.matchesGroupContainer(entryName)
                    // If another app from the same developer TeamID is still installed,
                    // keep shared Group Containers UNSELECTED by default so user can verify!
                    if matched && hasSameTeamSibling && !matchRules.isStrictBundleMatch(entryName) {
                        defaultSelected = false
                    }
                } else {
                    matched = matchRules.matches(entryName: entryName, allowPrefix: loc.allowPrefixMatch)
                }

                if matched {
                    seenPaths.insert(stdPath)
                    matchedCandidates.append((child, loc.kind, defaultSelected))
                }
            }
        }

        // Measure all matched artifacts with bounded concurrency
        let maxConcurrency = max(4, min(8, ProcessInfo.processInfo.activeProcessorCount - 2))
        var nextIndex = 0

        let measured = await withTaskGroup(of: AppArtifact.self) { group in
            func enqueueOne() {
                guard nextIndex < matchedCandidates.count, !Task.isCancelled else { return }
                let cand = matchedCandidates[nextIndex]
                nextIndex += 1
                group.addTask(priority: .userInitiated) {
                    let stats = FastDiskSizer.measure(url: cand.url)
                    return AppArtifact(
                        id: "art:\(cand.url.standardizedFileURL.path)",
                        name: cand.url.lastPathComponent,
                        path: cand.url.standardizedFileURL.path,
                        kind: cand.kind,
                        sizeBytes: stats.bytes,
                        isSelected: cand.defaultSelected
                    )
                }
            }

            for _ in 0..<min(maxConcurrency, matchedCandidates.count) {
                enqueueOne()
            }

            var out: [AppArtifact] = []
            for await art in group {
                out.append(art)
                enqueueOne()
            }
            return out
        }

        found.append(contentsOf: measured.sorted { $0.sizeBytes > $1.sizeBytes })
        return found
    }

    // MARK: - Strict Boundary & Sibling-Aware Matcher (Zero False Positives)

    struct MatchRules: Sendable {
        let bundleIDLower: String
        let appNameLower: String
        let fileBaseNameLower: String
        let compactAppName: String
        let compactFileBase: String
        let lastBundleSegment: String
        let teamIDLower: String?
        let otherInstalledBundleIDs: Set<String>
        let hasSameTeamSibling: Bool

        init(
            app: InstalledAppItem,
            otherInstalledBundleIDs: Set<String> = [],
            hasSameTeamSibling: Bool = false
        ) {
            self.bundleIDLower = app.bundleID.lowercased()
            self.appNameLower = app.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            self.fileBaseNameLower = app.url.deletingPathExtension().lastPathComponent
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            self.compactAppName = Self.compact(appNameLower)
            self.compactFileBase = Self.compact(fileBaseNameLower)
            let lastSeg = app.bundleID.split(separator: ".").last.map { String($0).lowercased() } ?? ""
            self.lastBundleSegment = AppUninstaller.genericStopTokens.contains(lastSeg) ? "" : lastSeg
            self.teamIDLower = app.teamID?.lowercased()
            self.otherInstalledBundleIDs = otherInstalledBundleIDs
            self.hasSameTeamSibling = hasSameTeamSibling
        }

        func isStrictBundleMatch(_ entryName: String) -> Bool {
            guard !bundleIDLower.isEmpty else { return false }
            let stem = Self.stripKnownSuffixes(entryName.lowercased())
            return Self.hasDelimitedToken(stem, token: bundleIDLower)
        }

        /// Returns true if another currently installed app owns `stem` MORE specifically than `self`.
        /// Example: uninstalling `com.foo.bar` must NEVER delete `com.foo.bar.canary.plist` when `com.foo.bar.canary` is installed!
        private func isOwnedByMoreSpecificSibling(stem: String) -> Bool {
            for sibling in otherInstalledBundleIDs {
                guard sibling.count > bundleIDLower.count else { continue }
                if Self.hasDelimitedToken(stem, token: sibling) {
                    return true
                }
            }
            return false
        }

        func matches(entryName: String, allowPrefix: Bool) -> Bool {
            let lower = entryName.lowercased()
            if lower.hasPrefix("com.apple.") || lower == "apple" || lower.hasPrefix("com.cleanlens.") {
                return false
            }

            let stem = Self.stripKnownSuffixes(lower)
            if isOwnedByMoreSpecificSibling(stem: stem) {
                return false
            }

            // 1. Exact or strict token-bounded bundleID match (e.g. com.foo.bar, com.foo.bar.helper, ByHost/com.foo.bar.UUID)
            if !bundleIDLower.isEmpty {
                if stem == bundleIDLower { return true }
                if stem.hasPrefix(bundleIDLower + ".") || stem.hasPrefix(bundleIDLower + "-") || stem.hasPrefix(bundleIDLower + "_") {
                    return true
                }
                // Strict boundary check: prevents `com.foo.bar` from matching `com.foo.barista`!
                if allowPrefix && Self.hasDelimitedToken(stem, token: bundleIDLower) {
                    return true
                }
            }

            // 2. Exact App Name / Bundle Filename match (e.g. "Spotify", "Discord", "WeChat")
            if !appNameLower.isEmpty && appNameLower.count >= 3 && !AppUninstaller.genericStopTokens.contains(appNameLower) {
                if stem == appNameLower { return true }
                if allowPrefix && (stem.hasPrefix(appNameLower + ".") || stem.hasPrefix(appNameLower + "_") || stem.hasPrefix(appNameLower + "-")) {
                    return true
                }
            }
            if !fileBaseNameLower.isEmpty && fileBaseNameLower != appNameLower &&
                fileBaseNameLower.count >= 3 && !AppUninstaller.genericStopTokens.contains(fileBaseNameLower) {
                if stem == fileBaseNameLower { return true }
                if allowPrefix && (stem.hasPrefix(fileBaseNameLower + ".") || stem.hasPrefix(fileBaseNameLower + "_") || stem.hasPrefix(fileBaseNameLower + "-")) {
                    return true
                }
                if allowPrefix && fileBaseNameLower.count >= 5 {
                    if Self.hasDelimitedToken(stem, token: fileBaseNameLower) {
                        return true
                    }
                    if stem.hasSuffix("." + fileBaseNameLower + "settings") {
                        return true
                    }
                }
            }

            // 3. Compact alphanumeric match (e.g. "Visual Studio Code" <-> "VisualStudioCode")
            let compactStem = Self.compact(stem)
            if compactAppName.count >= 5 && !AppUninstaller.genericStopTokens.contains(compactAppName) {
                if compactStem == compactAppName { return true }
            }
            if compactFileBase.count >= 5 && !AppUninstaller.genericStopTokens.contains(compactFileBase) {
                if compactStem == compactFileBase { return true }
            }

            // 4. Distinctive bundle last segment (e.g. com.jetbrains.intellij -> "intellij")
            if lastBundleSegment.count >= 6 && stem == lastBundleSegment {
                return true
            }

            return false
        }

        func matchesGroupContainer(_ entryName: String) -> Bool {
            let lower = entryName.lowercased()
            if lower.hasPrefix("com.apple.") || lower.hasPrefix("group.com.apple.") { return false }

            let stem = Self.stripKnownSuffixes(lower)
            if isOwnedByMoreSpecificSibling(stem: stem) {
                return false
            }

            // 1. Strict delimited bundleID inside group container name (e.g. group.com.foo.bar or TEAMID.com.foo.bar)
            if !bundleIDLower.isEmpty && Self.hasDelimitedToken(stem, token: bundleIDLower) {
                return true
            }

            // 2. TeamID + strict delimited app token (NEVER match TeamID alone!)
            if let tid = teamIDLower, !tid.isEmpty, lower.hasPrefix(tid + ".") {
                let remainder = String(lower.dropFirst(tid.count + 1))
                if !lastBundleSegment.isEmpty && lastBundleSegment.count >= 5
                    && Self.hasDelimitedToken(remainder, token: lastBundleSegment) {
                    return true
                }
                if compactAppName.count >= 5 && Self.compact(remainder) == compactAppName {
                    return true
                }
            }

            return false
        }

        /// Checks that `token` appears inside `haystack` bounded strictly by string boundaries or delimiters (`.`, `-`, `_`, ` `).
        static func hasDelimitedToken(_ haystack: String, token: String) -> Bool {
            guard !token.isEmpty else { return false }
            let delimiters: Set<Character> = [".", "-", "_", " "]
            var searchStart = haystack.startIndex
            while let range = haystack.range(of: token, range: searchStart..<haystack.endIndex) {
                let beforeOK = (range.lowerBound == haystack.startIndex)
                    || delimiters.contains(haystack[haystack.index(before: range.lowerBound)])
                let afterOK = (range.upperBound == haystack.endIndex)
                    || delimiters.contains(haystack[range.upperBound])
                if beforeOK && afterOK {
                    return true
                }
                searchStart = range.upperBound
            }
            return false
        }

        /// Strips known macOS file suffixes ordered LONGEST FIRST so `.lssharedfilelist.plist` strips properly before `.plist`.
        static func stripKnownSuffixes(_ s: String) -> String {
            let suffixes = [
                ".lssharedfilelist.plist",
                ".binarycookies",
                ".savedstate",
                ".plist",
                ".crash",
                ".log",
                ".ips"
            ]
            var cur = s
            for suf in suffixes where cur.hasSuffix(suf) {
                cur = String(cur.dropLast(suf.count))
                break
            }
            return cur
        }

        private static func compact(_ s: String) -> String {
            s.filter { $0.isLetter || $0.isNumber }
        }
    }

    // MARK: - Input Method TIS Deactivation, Embedded PlugIn Disable & Process Teardown

    /// Disables all Carbon TIS input sources belonging to `bundleID` (and switches away first if currently active)
    /// so macOS TextInputMenuAgent will not respawn the Input Method while uninstalling.
    @MainActor
    static func disableInputSourcesIfNeeded(bundleID: String) {
        let target = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !target.isEmpty else { return }

        guard let allSources = TISCreateInputSourceList(nil, true)?.takeRetainedValue() as? [TISInputSource] else {
            return
        }

        func sourceID(_ src: TISInputSource) -> String {
            guard let ptr = TISGetInputSourceProperty(src, kTISPropertyInputSourceID) else { return "" }
            return (Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String).lowercased()
        }

        func isEnabled(_ src: TISInputSource) -> Bool {
            guard let ptr = TISGetInputSourceProperty(src, kTISPropertyInputSourceIsEnabled) else { return false }
            return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(ptr).takeUnretainedValue())
        }

        func matchesTarget(_ id: String) -> Bool {
            id == target || id.hasPrefix(target + ".")
        }

        // 1. If the currently active input source is the one being uninstalled, switch to a safe keyboard first.
        if let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
           matchesTarget(sourceID(current)) {
            let preferredFallbacks = ["com.apple.keylayout.abc", "com.apple.keylayout.us"]
            var switched = false
            for fallbackID in preferredFallbacks {
                if let fallback = allSources.first(where: { sourceID($0) == fallbackID && isEnabled($0) }) {
                    _ = TISSelectInputSource(fallback)
                    switched = true
                    break
                }
            }
            if !switched,
               let anyOther = allSources.first(where: { !matchesTarget(sourceID($0)) && isEnabled($0) }) {
                _ = TISSelectInputSource(anyOther)
            }
        }

        // 2. Disable every matching input source & subtype so macOS stops respawning it.
        for src in allSources where matchesTarget(sourceID(src)) {
            _ = TISDisableInputSource(src)
        }
    }

    /// Tells macOS `pluginkit` to ignore embedded `.appex` extensions (e.g. FinderSync) before removing the bundle.
    static func disableEmbeddedPlugIns(at appPath: String) {
        let fm = FileManager.default
        let pluginsDir = URL(fileURLWithPath: appPath).appendingPathComponent("Contents/PlugIns", isDirectory: true)
        guard let entries = try? fm.contentsOfDirectory(at: pluginsDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return
        }
        for entry in entries where entry.pathExtension.lowercased() == "appex" {
            let plistURL = entry.appendingPathComponent("Contents/Info.plist")
            guard let extID = (NSDictionary(contentsOf: plistURL)?["CFBundleIdentifier"] as? String),
                  !extID.isEmpty,
                  !extID.lowercased().hasPrefix("com.apple.") else { continue }
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
            proc.arguments = ["-e", "ignore", "-i", extID]
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            try? proc.run()
            proc.waitUntilExit()
        }
    }

    /// Returns PIDs of all running processes whose executable path resides inside `appPath/Contents/...`
    /// (catches Input Methods, LSBackgroundOnly helpers, and embedded `.appex` plugins invisible to NSWorkspace).
    static func runningPIDsInsideApp(appPath: String) -> [pid_t] {
        let stdPath = URL(fileURLWithPath: appPath).standardizedFileURL.path
        let prefix = stdPath.hasSuffix("/") ? stdPath : stdPath + "/"
        let myPID = getpid()

        let byteCount = proc_listallpids(nil, 0)
        guard byteCount > 0 else { return [] }
        let count = Int(byteCount) / MemoryLayout<pid_t>.size + 64
        var pids = [pid_t](repeating: 0, count: count)
        let actualBytes = proc_listallpids(&pids, Int32(count * MemoryLayout<pid_t>.size))
        guard actualBytes > 0 else { return [] }
        let actualCount = Int(actualBytes) / MemoryLayout<pid_t>.size

        var matched: [pid_t] = []
        var pathBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        for i in 0..<min(actualCount, pids.count) {
            let pid = pids[i]
            guard pid > 0, pid != myPID else { continue }
            let len = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
            if len > 0 {
                let execPath = String(cString: pathBuf)
                if execPath.hasPrefix(prefix) {
                    matched.append(pid)
                }
            }
        }
        return matched
    }

    /// Terminates any lingering processes launched from an already-removed app bundle path.
    static func killProcessesInsideRemovedApp(appPath: String) {
        let pids = runningPIDsInsideApp(appPath: appPath)
        for pid in pids {
            kill(pid, SIGTERM)
        }
        if !pids.isEmpty {
            usleep(250_000)
            for pid in runningPIDsInsideApp(appPath: appPath) {
                kill(pid, SIGKILL)
            }
        }
    }

    // MARK: - Gracefully Quit Running App (Including Input Methods & Embedded Extensions) Before Uninstall

    @MainActor
    static func terminateRunningApp(bundleID: String, appPath: String) async -> Bool {
        let lowerID = bundleID.lowercased()
        let stdPath = URL(fileURLWithPath: appPath).standardizedFileURL.path
        let nestedPrefix = stdPath.hasSuffix("/") ? stdPath : stdPath + "/"

        let running = NSWorkspace.shared.runningApplications.filter { proc in
            let matchID = !lowerID.isEmpty && proc.bundleIdentifier?.lowercased() == lowerID
            let procPath = proc.bundleURL?.standardizedFileURL.path ?? ""
            let matchPath = (procPath == stdPath) || procPath.hasPrefix(nestedPrefix)
            return matchID || matchPath
        }

        for proc in running {
            proc.terminate()
        }
        let extraPIDs = runningPIDsInsideApp(appPath: stdPath)
        for pid in extraPIDs {
            kill(pid, SIGTERM)
        }

        if running.isEmpty && extraPIDs.isEmpty { return true }

        // Wait up to 2.5 seconds for graceful exit
        for _ in 0..<25 {
            if running.allSatisfy({ $0.isTerminated }) && runningPIDsInsideApp(appPath: stdPath).isEmpty {
                return true
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }

        // Force terminate any remaining instances (including stubborn IME / FinderSync extensions)
        for proc in running where !proc.isTerminated {
            proc.forceTerminate()
        }
        for pid in runningPIDsInsideApp(appPath: stdPath) {
            kill(pid, SIGKILL)
        }
        try? await Task.sleep(nanoseconds: 300_000_000)
        return running.allSatisfy { $0.isTerminated } && runningPIDsInsideApp(appPath: stdPath).isEmpty
    }
}
