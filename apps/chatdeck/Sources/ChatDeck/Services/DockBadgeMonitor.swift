import AppKit
import ApplicationServices
import Foundation

/// Reads unread badge strings directly from macOS Dock items via Accessibility (`AXStatusLabel`).
/// Completely safe — never injects into or inspects target chat apps' memory or network.
@MainActor
final class DockBadgeMonitor: ObservableObject {
    static let shared = DockBadgeMonitor()

    /// Map of bundleIdentifier -> badge string (e.g. "3", "99+", "•").
    @Published private(set) var badgesByBundleID: [String: String] = [:]

    private var timer: Timer?
    private let workerQueue = DispatchQueue(label: "com.chatdeck.dockBadgeMonitor", qos: .utility)
    private var isPolling = false

    private init() {}

    func start() {
        stop()
        pollOnce()
        timer = Timer.scheduledTimer(withTimeInterval: 1.8, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.pollOnce()
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func badge(for app: ManagedApp) -> String? {
        badgesByBundleID[app.bundleIdentifier]
    }

    func pollOnce() {
        guard AccessibilityHelper.isTrusted else {
            if !badgesByBundleID.isEmpty {
                badgesByBundleID = [:]
            }
            return
        }
        guard !isPolling else { return }
        isPolling = true

        let managedApps = SettingsStore.shared.apps
        let syncDockBadge = SettingsStore.shared.settings.syncCombinedDockBadge

        workerQueue.async { [weak self] in
            let fetched = Self.fetchDockBadges(for: managedApps)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isPolling = false
                if self.badgesByBundleID != fetched {
                    self.badgesByBundleID = fetched
                }
                self.updateOwnDockTileBadge(fetched: fetched, managedApps: managedApps, enabled: syncDockBadge)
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

        var numericSum = 0
        var hasOverflow = false
        var hasDotOnly = false

        for app in managedApps {
            guard let label = fetched[app.bundleIdentifier]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !label.isEmpty else { continue }
            if let num = Int(label) {
                numericSum += num
            } else if label.hasSuffix("+"), let num = Int(label.dropLast()) {
                numericSum += num
                hasOverflow = true
            } else {
                hasDotOnly = true
            }
        }

        let targetLabel: String?
        if numericSum > 99 || hasOverflow {
            targetLabel = "99+"
        } else if numericSum > 0 {
            targetLabel = "\(numericSum)"
        } else if hasDotOnly {
            targetLabel = "•"
        } else {
            targetLabel = nil
        }

        if NSApp.dockTile.badgeLabel != targetLabel {
            NSApp.dockTile.badgeLabel = targetLabel
        }
    }

    private nonisolated static func fetchDockBadges(for managedApps: [ManagedApp]) -> [String: String] {
        guard let dockApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            return [:]
        }

        let dockElement = AXUIElementCreateApplication(dockApp.processIdentifier)
        guard let children = AccessibilityHelper.copyAttribute(dockElement, kAXChildrenAttribute) as? [AXUIElement] else {
            return [:]
        }

        // Build lookup by bundle ID and lowercase display name
        let managedBundleIDs = Set(managedApps.map(\.bundleIdentifier))
        var nameToBundleID: [String: String] = [:]
        for app in managedApps {
            nameToBundleID[app.displayName.lowercased()] = app.bundleIdentifier
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleIdentifier).first,
               let localized = running.localizedName?.lowercased() {
                nameToBundleID[localized] = app.bundleIdentifier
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
                guard let statusLabel = AccessibilityHelper.stringAttribute(item, "AXStatusLabel")?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                      !statusLabel.isEmpty else {
                    continue
                }

                // Prefer resolving exact bundle ID via AXURL
                if let urlRef = AccessibilityHelper.copyAttribute(item, kAXURLAttribute) {
                    let url: URL?
                    if let nsURL = urlRef as? URL {
                        url = nsURL
                    } else if let str = urlRef as? String {
                        url = URL(string: str)
                    } else {
                        url = nil
                    }

                    if let appURL = url,
                       let bundleID = Bundle(url: appURL)?.bundleIdentifier,
                       managedBundleIDs.contains(bundleID) {
                        result[bundleID] = statusLabel
                        continue
                    }
                }

                // Fallback: match Dock item title
                if let title = AccessibilityHelper.stringAttribute(item, kAXTitleAttribute)?.lowercased(),
                   let bundleID = nameToBundleID[title] {
                    result[bundleID] = statusLabel
                }
            }
        }

        return result
    }
}
