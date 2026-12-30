import AppKit
import Foundation

/// Represents a macOS application managed inside ChatDeck.
struct ManagedApp: Identifiable, Codable, Equatable, Hashable {
    var id: UUID
    var bundleIdentifier: String
    var displayName: String
    /// Optional explicit app bundle path (helpful for nested apps like Telegram.localized/Telegram.app).
    var appPath: String?
    /// When true, this app is temporarily detached from automatic window snapping/hiding.
    var isDetached: Bool

    init(
        id: UUID = UUID(),
        bundleIdentifier: String,
        displayName: String,
        appPath: String? = nil,
        isDetached: Bool = false
    ) {
        self.id = id
        self.bundleIdentifier = bundleIdentifier
        self.displayName = displayName
        self.appPath = appPath
        self.isDetached = isDetached
    }

    /// Resolves the `.app` URL on disk using bundleIdentifier or stored path.
    func resolveAppURL() -> URL? {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
            return url
        }
        if let path = appPath, FileManager.default.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    /// Returns the running NSRunningApplication if currently launched.
    func runningApplication() -> NSRunningApplication? {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
        return apps.first(where: { !$0.isTerminated && $0.activationPolicy == .regular }) ?? apps.first(where: { !$0.isTerminated })
    }

    /// Loads a pre-rasterized bitmap icon cached by bundle ID to avoid expensive IconServices re-queries during SwiftUI updates.
    func loadIcon() -> NSImage {
        AppIconCache.shared.icon(for: self)
    }

    var isInstalled: Bool {
        resolveAppURL() != nil || runningApplication() != nil
    }

    /// Built-in default presets for Telegram, QQ, WeChat, and WeCom.
    static func defaultPresets() -> [ManagedApp] {
        var result: [ManagedApp] = []

        // 1. Telegram (supports native Telegram & Telegram Desktop)
        let telegramCandidates: [(String, String)] = [
            ("ru.keepcoder.Telegram", "Telegram"),
            ("org.telegram.desktop", "Telegram")
        ]
        if let found = telegramCandidates.first(where: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.0) != nil }) {
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: found.0)
            result.append(ManagedApp(bundleIdentifier: found.0, displayName: found.1, appPath: url?.path))
        } else {
            result.append(ManagedApp(bundleIdentifier: "ru.keepcoder.Telegram", displayName: "Telegram"))
        }

        // 2. QQ
        let qqURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.tencent.qq")
        result.append(ManagedApp(bundleIdentifier: "com.tencent.qq", displayName: "QQ", appPath: qqURL?.path))

        // 3. 微信 (WeChat)
        let wechatURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.tencent.xinWeChat")
        result.append(ManagedApp(bundleIdentifier: "com.tencent.xinWeChat", displayName: "微信", appPath: wechatURL?.path))

        // 4. 企业微信 (WeCom)
        let wecomURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.tencent.WeWorkMac")
        result.append(ManagedApp(bundleIdentifier: "com.tencent.WeWorkMac", displayName: "企业微信", appPath: wecomURL?.path))

        return result
    }
}

/// Discovered macOS app candidate shown in the "Add More Apps" picker.
struct DiscoveredApp: Identifiable, Hashable {
    var id: String { bundleIdentifier }
    let bundleIdentifier: String
    let displayName: String
    let appURL: URL
    let isPopularChat: Bool
    let isRunning: Bool
}

/// Caches pre-rasterized @2x bitmap icons so SwiftUI never triggers IconServices/LaunchServices on redraws.
final class AppIconCache {
    static let shared = AppIconCache()
    private var cache: [String: NSImage] = [:]
    private let lock = NSLock()

    private init() {}

    func icon(for app: ManagedApp) -> NSImage {
        let key = "\(app.bundleIdentifier)@128"
        lock.lock()
        if let cached = cache[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let source: NSImage
        if let running = app.runningApplication(), let img = running.icon {
            source = img
        } else if let url = app.resolveAppURL() {
            source = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            return NSImage(systemSymbolName: "app.dashed", accessibilityDescription: app.displayName) ?? NSImage()
        }

        let rasterized = rasterize(source, pixelSize: 128)
        lock.lock()
        cache[key] = rasterized
        lock.unlock()
        return rasterized
    }

    func icon(forPath path: String, bundleID: String) -> NSImage {
        let key = "\(bundleID)@96"
        lock.lock()
        if let cached = cache[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let source = NSWorkspace.shared.icon(forFile: path)
        let rasterized = rasterize(source, pixelSize: 96)
        lock.lock()
        cache[key] = rasterized
        lock.unlock()
        return rasterized
    }

    private func rasterize(_ image: NSImage, pixelSize: Int) -> NSImage {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelSize,
            pixelsHigh: pixelSize,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return image
        }
        rep.size = NSSize(width: CGFloat(pixelSize) / 2.0, height: CGFloat(pixelSize) / 2.0)

        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            ctx.imageInterpolation = .high
            image.draw(
                in: NSRect(x: 0, y: 0, width: rep.size.width, height: rep.size.height),
                from: .zero,
                operation: .copy,
                fraction: 1.0
            )
        }
        NSGraphicsContext.restoreGraphicsState()

        let result = NSImage(size: rep.size)
        result.addRepresentation(rep)
        return result
    }
}
