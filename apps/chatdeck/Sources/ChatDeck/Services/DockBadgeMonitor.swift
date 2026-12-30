import AppKit
import ApplicationServices
import ChatDeckCore
import CoreServices
import Foundation

/// Reads unread badge labels for managed apps directly from macOS LaunchServices (`StatusLabel` via
/// CoreServices — the canonical source used by macOS Dock, working even when apps are hidden or unpinned),
/// with macOS Dock Accessibility (`AXStatusLabel`) as a secondary fallback.
@MainActor
final class DockBadgeMonitor: ObservableObject {
    static let shared = DockBadgeMonitor()

    /// Map of bundleIdentifier -> normalized badge string (e.g. "1", "12", "99+", "•").
    @Published private(set) var badgesByBundleID: [String: String] = [:]

    private var timer: Timer?
    private let workerQueue = DispatchQueue(label: "com.chatdeck.dockBadgeMonitor", qos: .utility)
    private var isPolling = false

    private init() {}

    func start() {
        stop()
        pollOnce()
        let t = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.pollOnce()
            }
        }
        t.tolerance = 0.35
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func badge(for app: ManagedApp) -> String? {
        badgesByBundleID[app.bundleIdentifier]
    }

    func refreshOwnDockTileBadge() {
        updateOwnDockTileBadge(
            fetched: badgesByBundleID,
            managedApps: SettingsStore.shared.apps,
            enabled: SettingsStore.shared.settings.syncCombinedDockBadge
        )
    }

    func pollOnce() {
        guard !isPolling else { return }
        isPolling = true

        let managedApps = SettingsStore.shared.apps
        let axTrusted = AccessibilityHelper.isTrusted

        workerQueue.async { [weak self] in
            let fetched = Self.fetchBadges(for: managedApps, allowAXFallback: axTrusted)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isPolling = false
                if self.badgesByBundleID != fetched {
                    self.badgesByBundleID = fetched
                }
                // Read current settings on MainActor so toggling `syncCombinedDockBadge` mid-poll takes effect immediately.
                self.updateOwnDockTileBadge(
                    fetched: fetched,
                    managedApps: SettingsStore.shared.apps,
                    enabled: SettingsStore.shared.settings.syncCombinedDockBadge
                )
            }
        }
    }

    private func updateOwnDockTileBadge(fetched: [String: String], managedApps: [ManagedApp], enabled: Bool) {
        guard enabled else {
            if NSApp.dockTile.badgeLabel != nil {
                NSApp.dockTile.badgeLabel = nil
            }
            return
        }

        let labels = managedApps.compactMap { fetched[$0.bundleIdentifier] }
        let targetLabel = BadgeLabelFormatter.combinedBadge(from: labels)
        if NSApp.dockTile.badgeLabel != targetLabel {
            NSApp.dockTile.badgeLabel = targetLabel
        }
    }

    // MARK: - Badge Fetching (LaunchServices Primary + Dock AX Fallback)

    private nonisolated static func fetchBadges(for managedApps: [ManagedApp], allowAXFallback: Bool) -> [String: String] {
        let lsReader = LaunchServicesBadgeReader.shared
        let result = lsReader.fetchBadges(for: managedApps)

        // Only fall back to Dock Accessibility tree traversal if LaunchServices private APIs are unavailable.
        // Previously, any app with 0 unread messages (`result[bid] == nil`) triggered a full Dock AX scan every 1.2s!
        if allowAXFallback && !lsReader.isAvailable {
            return fetchDockAXBadges(for: managedApps)
        }

        return result
    }

    /// Secondary fallback reading macOS Dock Accessibility items (`AXStatusLabel`).
    private nonisolated static func fetchDockAXBadges(for managedApps: [ManagedApp]) -> [String: String] {
        guard let dockApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            return [:]
        }

        let dockElement = AXUIElementCreateApplication(dockApp.processIdentifier)
        guard let children = AccessibilityHelper.copyAttribute(dockElement, kAXChildrenAttribute) as? [AXUIElement] else {
            return [:]
        }

        let managedBundleIDs = Set(managedApps.map(\.bundleIdentifier))
        var nameToBundleID: [String: String] = [:]
        for app in managedApps {
            nameToBundleID[app.displayName.lowercased()] = app.bundleIdentifier
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleIdentifier).first,
               let localized = running.localizedName?.lowercased() {
                nameToBundleID[localized] = app.bundleIdentifier
            }
            if let url = app.resolveAppURL(), let bundle = Bundle(url: url) {
                if let displayName = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String {
                    nameToBundleID[displayName.lowercased()] = app.bundleIdentifier
                }
                if let bundleName = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String {
                    nameToBundleID[bundleName.lowercased()] = app.bundleIdentifier
                }
            }
        }

        var result: [String: String] = [:]

        for child in children {
            let role = AccessibilityHelper.stringAttribute(child, kAXRoleAttribute)
            guard role == kAXListRole else { continue }
            guard let dockItems = AccessibilityHelper.copyAttribute(child, kAXChildrenAttribute) as? [AXUIElement] else {
                continue
            }

            for item in dockItems {
                guard let rawStatus = AccessibilityHelper.copyAttribute(item, "AXStatusLabel"),
                      let normalized = BadgeLabelFormatter.normalize(rawStatus) else {
                    continue
                }

                if let urlRef = AccessibilityHelper.copyAttribute(item, kAXURLAttribute) {
                    let url: URL?
                    if let nsURL = urlRef as? URL {
                        url = nsURL
                    } else if CFGetTypeID(urlRef) == CFURLGetTypeID() {
                        url = (urlRef as! CFURL) as URL
                    } else if let str = urlRef as? String {
                        url = URL(string: str)
                    } else {
                        url = nil
                    }

                    if let appURL = url,
                       let bundleID = Bundle(url: appURL)?.bundleIdentifier,
                       managedBundleIDs.contains(bundleID) {
                        result[bundleID] = normalized
                        continue
                    }
                }

                if let title = AccessibilityHelper.stringAttribute(item, kAXTitleAttribute)?.lowercased(),
                   let bundleID = nameToBundleID[title] {
                    result[bundleID] = normalized
                }
            }
        }

        return result
    }
}

/// Fast (~3ms), zero-subprocess reader for macOS LaunchServices `StatusLabel` metadata.
/// Uses `_LSASNCreateWithPid` + `_LSCopyApplicationInformation` from `CoreServices.framework`,
/// with `_LSCopyRunningApplicationArray` as a fallback if `_LSASNCreateWithPid` is unavailable.
private final class LaunchServicesBadgeReader: @unchecked Sendable {
    static let shared = LaunchServicesBadgeReader()

    private typealias ASNCreateWithPidFn = @convention(c) (CFAllocator?, pid_t) -> Unmanaged<CFTypeRef>?
    private typealias CopyRunningAppsFn = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias CopyAppInfoFn = @convention(c) (Int32, CFTypeRef, CFArray?) -> Unmanaged<CFDictionary>?

    private let createASNWithPid: ASNCreateWithPidFn?
    private let copyRunningApps: CopyRunningAppsFn?
    private let copyAppInfo: CopyAppInfoFn?

    var isAvailable: Bool {
        copyAppInfo != nil && (createASNWithPid != nil || copyRunningApps != nil)
    }

    /// `kLSDefaultSessionID` (-2) targets the current logged-in Aqua session.
    private let defaultSessionID: Int32 = -2

    private init() {
        guard let handle = dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_LAZY) else {
            self.createASNWithPid = nil
            self.copyRunningApps = nil
            self.copyAppInfo = nil
            return
        }

        self.createASNWithPid = dlsym(handle, "_LSASNCreateWithPid").map { unsafeBitCast($0, to: ASNCreateWithPidFn.self) }
        self.copyRunningApps = dlsym(handle, "_LSCopyRunningApplicationArray").map { unsafeBitCast($0, to: CopyRunningAppsFn.self) }
        self.copyAppInfo = dlsym(handle, "_LSCopyApplicationInformation").map { unsafeBitCast($0, to: CopyAppInfoFn.self) }
    }

    func fetchBadges(for managedApps: [ManagedApp]) -> [String: String] {
        guard let copyAppInfo else { return [:] }

        var result: [String: String] = [:]

        // Fast path: query only the PIDs of currently running managed apps (~3ms total).
        if let createASNWithPid {
            let keys = ["StatusLabel"] as CFArray
            for app in managedApps {
                let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleIdentifier)
                    .filter { !$0.isTerminated }
                for running in runningApps {
                    guard let asn = createASNWithPid(kCFAllocatorDefault, running.processIdentifier)?.takeRetainedValue(),
                          let info = copyAppInfo(defaultSessionID, asn, keys)?.takeRetainedValue() as? [String: Any],
                          let badge = BadgeLabelFormatter.extractFromStatusLabel(info["StatusLabel"]) else {
                        continue
                    }
                    result[app.bundleIdentifier] = badge
                    break
                }
            }
            return result
        }

        // Fallback path: scan running ASNs if `_LSASNCreateWithPid` is ever unavailable.
        guard let copyRunningApps,
              let asns = copyRunningApps(defaultSessionID)?.takeRetainedValue() as? [AnyObject] else {
            return [:]
        }

        let managedBundleIDs = Set(managedApps.map(\.bundleIdentifier))
        let keys = ["CFBundleIdentifier", "StatusLabel"] as CFArray
        for asn in asns {
            guard let info = copyAppInfo(defaultSessionID, asn, keys)?.takeRetainedValue() as? [String: Any],
                  let bid = info["CFBundleIdentifier"] as? String,
                  managedBundleIDs.contains(bid),
                  let badge = BadgeLabelFormatter.extractFromStatusLabel(info["StatusLabel"]) else {
                continue
            }
            result[bid] = badge
        }

        return result
    }
}
