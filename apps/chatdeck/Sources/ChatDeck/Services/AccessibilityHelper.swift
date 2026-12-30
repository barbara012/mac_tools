import AppKit
import ApplicationServices
import ChatDeckCore
import Darwin
import Foundation

private typealias CGSConnectionID = UInt32

/// Dynamically resolves private macOS WindowServer/AX SPIs via `dlsym` so ChatDeck gains ~10µs
/// live bounds & direct CGWindowID lookup without risking a dyld launch crash if Apple ever renames
/// or removes a private symbol in a future macOS release (public CGWindowList fallbacks handle nil).
private final class PrivateWindowSPIs: @unchecked Sendable {
    static let shared = PrivateWindowSPIs()

    typealias AXUIElementGetWindowFn = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    typealias CGSMainConnectionIDFn = @convention(c) () -> CGSConnectionID
    typealias CGSGetWindowBoundsFn = @convention(c) (CGSConnectionID, CGWindowID, UnsafeMutablePointer<CGRect>) -> CGError

    let axUIElementGetWindow: AXUIElementGetWindowFn?
    let cgsMainConnectionID: CGSMainConnectionIDFn?
    let cgsGetWindowBounds: CGSGetWindowBoundsFn?

    private init() {
        let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
        self.axUIElementGetWindow = dlsym(rtldDefault, "_AXUIElementGetWindow").map {
            unsafeBitCast($0, to: AXUIElementGetWindowFn.self)
        }
        self.cgsMainConnectionID = dlsym(rtldDefault, "CGSMainConnectionID").map {
            unsafeBitCast($0, to: CGSMainConnectionIDFn.self)
        }
        self.cgsGetWindowBounds = dlsym(rtldDefault, "CGSGetWindowBounds").map {
            unsafeBitCast($0, to: CGSGetWindowBoundsFn.self)
        }
    }
}

/// Thread-safe wrapper around AXUIElement for passing across boundaries when needed.
final class AXElementBox: @unchecked Sendable, Equatable {
    let element: AXUIElement

    init(_ element: AXUIElement) {
        self.element = element
    }

    static func == (lhs: AXElementBox, rhs: AXElementBox) -> Bool {
        CFEqual(lhs.element, rhs.element)
    }
}

enum AccessibilityHelper {
    /// Checks whether the current process has Accessibility permission.
    static var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// Prompts the macOS system dialog requesting Accessibility permission.
    @discardableResult
    static func requestPermissionPrompt() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// Opens System Settings directly to Privacy & Security -> Accessibility.
    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Coordinate Conversion (AppKit bottom-left <-> AX/Quartz top-left)

    /// Height of the primary display (the screen whose origin is (0, 0)), thread-safe via CoreGraphics.
    static func primaryScreenHeight() -> CGFloat {
        let h = CGDisplayBounds(CGMainDisplayID()).height
        if h > 0 {
            return h
        }
        return 900
    }

    /// Converts AppKit screen rect (bottom-left origin) to Accessibility/Quartz rect (top-left origin).
    static func cocoaToAX(_ cocoaRect: CGRect) -> CGRect {
        let primaryH = primaryScreenHeight()
        let axY = primaryH - (cocoaRect.origin.y + cocoaRect.size.height)
        return CGRect(x: cocoaRect.origin.x, y: axY, width: cocoaRect.size.width, height: cocoaRect.size.height)
    }

    /// Converts Accessibility/Quartz rect (top-left origin) to AppKit screen rect (bottom-left origin).
    static func axToCocoa(_ axRect: CGRect) -> CGRect {
        let primaryH = primaryScreenHeight()
        let cocoaY = primaryH - (axRect.origin.y + axRect.size.height)
        return CGRect(x: axRect.origin.x, y: cocoaY, width: axRect.size.width, height: axRect.size.height)
    }

    // MARK: - AX Attribute Helpers

    /// Short AX IPC timeout (seconds) so a beachballing/stalled chat app never freezes ChatDeck
    /// or causes global keyboard event taps to time out (macOS default is 6.0s).
    static let defaultMessagingTimeout: Float = 0.35

    static func makeApplicationElement(pid: pid_t, timeout: Float = defaultMessagingTimeout) -> AXUIElement {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, timeout)
        return appElement
    }

    static func applyMessagingTimeout(_ element: AXUIElement, timeout: Float = defaultMessagingTimeout) {
        AXUIElementSetMessagingTimeout(element, timeout)
    }

    static func copyAttribute(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard err == .success else { return nil }
        return value
    }

    static func stringAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
        copyAttribute(element, attribute) as? String
    }

    static func boolAttribute(_ element: AXUIElement, _ attribute: String) -> Bool? {
        if let num = copyAttribute(element, attribute) as? NSNumber {
            return num.boolValue
        }
        return nil
    }

    static func isAttributeSettable(_ element: AXUIElement, _ attribute: String) -> Bool {
        var settable: DarwinBoolean = false
        let err = AXUIElementIsAttributeSettable(element, attribute as CFString, &settable)
        return err == .success && settable.boolValue
    }

    static func windowPosition(_ window: AXUIElement) -> CGPoint? {
        guard let value = copyAttribute(window, kAXPositionAttribute),
              CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        guard AXValueGetValue(value as! AXValue, .cgPoint, &point) else { return nil }
        return point
    }

    static func windowSize(_ window: AXUIElement) -> CGSize? {
        guard let value = copyAttribute(window, kAXSizeAttribute),
              CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        guard AXValueGetValue(value as! AXValue, .cgSize, &size) else { return nil }
        return size
    }

    /// Returns the window frame in AppKit screen coordinates (bottom-left origin).
    static func windowCocoaFrame(_ window: AXUIElement) -> CGRect? {
        guard let pos = windowPosition(window), let size = windowSize(window) else { return nil }
        guard size.width > 1, size.height > 1 else { return nil }
        return axToCocoa(CGRect(origin: pos, size: size))
    }

    /// Resolves the WindowServer `CGWindowID` for an `AXUIElement` window so we can read live
    /// drag/resize bounds directly from WindowServer at 120Hz with zero cross-process AX IPC lag.
    static func cgWindowID(for window: AXUIElement, pid: pid_t) -> CGWindowID? {
        var wid: CGWindowID = 0
        if let getWin = PrivateWindowSPIs.shared.axUIElementGetWindow,
           getWin(window, &wid) == .success, wid != 0 {
            return wid
        }

        // Public API fallback: match by owner PID and closest frame in CGWindowList
        guard let targetPos = windowPosition(window),
              let targetSize = windowSize(window),
              let infoList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }

        var bestID: CGWindowID?
        var bestDistance = CGFloat.greatestFiniteMagnitude

        for info in infoList {
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t, ownerPID == pid,
                  let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let num = info[kCGWindowNumber as String] as? UInt32,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else {
                continue
            }

            let dist = abs(bounds.origin.x - targetPos.x)
                + abs(bounds.origin.y - targetPos.y)
                + abs(bounds.size.width - targetSize.width)
                + abs(bounds.size.height - targetSize.height)
            if dist < bestDistance {
                bestDistance = dist
                bestID = num
            }
        }
        return bestDistance < 20 ? bestID : nil
    }

    /// Finds the primary on-screen normal (layer 0) window for a PID using public CoreGraphics
    /// `CGWindowListCopyWindowInfo` (requires zero Accessibility permissions — used to align & follow
    /// OS-protected apps such as Apple Messages / `com.apple.MobileSMS` where macOS returns `kAXErrorAPIDisabled`).
    static func findPrimaryOnScreenCGWindow(for pid: pid_t) -> (windowID: CGWindowID, cocoaFrame: CGRect)? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }

        var best: (windowID: CGWindowID, cocoaFrame: CGRect, area: CGFloat)?
        for info in list {
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t, ownerPID == pid,
                  let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let num = info[kCGWindowNumber as String] as? UInt32, num != 0,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.width >= 260, bounds.height >= 220 else {
                continue
            }
            let alpha = (info[kCGWindowAlpha as String] as? Double) ?? 1.0
            guard alpha > 0.01 else { continue }

            let area = bounds.width * bounds.height
            if best == nil || area > best!.area {
                best = (num, axToCocoa(bounds), area)
            }
        }
        guard let best else { return nil }
        return (best.windowID, best.cocoaFrame)
    }

    /// Queries live window bounds directly from WindowServer (`CGSGetWindowBounds`, ~0.01ms, zero heap allocations)
    /// with public `CGWindowListCopyWindowInfo` fallback. Safe to run on every hardware VSYNC frame (120Hz/144Hz).
    static func liveWindowCocoaFrame(windowID: CGWindowID) -> CGRect? {
        guard windowID != 0 else { return nil }

        var cgBounds = CGRect.zero
        if let mainConn = PrivateWindowSPIs.shared.cgsMainConnectionID,
           let getBounds = PrivateWindowSPIs.shared.cgsGetWindowBounds,
           getBounds(mainConn(), windowID, &cgBounds) == .success,
           cgBounds.width > 1, cgBounds.height > 1 {
            return axToCocoa(cgBounds)
        }

        guard let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, windowID) as? [[String: Any]],
              let info = list.first,
              let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
              let fallbackBounds = CGRect(dictionaryRepresentation: boundsDict),
              fallbackBounds.width > 1, fallbackBounds.height > 1 else {
            return nil
        }
        return axToCocoa(fallbackBounds)
    }

    static func setWindowPosition(_ window: AXUIElement, axPoint: CGPoint) -> Bool {
        var pt = axPoint
        guard let val = AXValueCreate(.cgPoint, &pt) else { return false }
        return AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, val) == .success
    }

    static func setWindowSize(_ window: AXUIElement, size: CGSize) -> Bool {
        var sz = size
        guard let val = AXValueCreate(.cgSize, &sz) else { return false }
        return AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, val) == .success
    }

    /// Sets window frame using AppKit coordinates:
    /// - Same display & same size: single `AXPosition` call.
    /// - Same display & growing: `AXPosition` first, then `AXSize`.
    /// - Cross-display, shrinking, or unknown size: `AXSize -> AXPosition -> AXSize` for macOS multi-monitor reliability.
    @discardableResult
    static func setWindowCocoaFrame(
        _ window: AXUIElement,
        cocoaRect: CGRect,
        setSize: Bool = true,
        isCrossDisplay: Bool = false
    ) -> Bool {
        let axRect = cocoaToAX(cocoaRect)
        let curSize = (setSize && !isCrossDisplay) ? windowSize(window) : nil
        let plan = WindowFrameApplyPlan.plan(
            currentSize: curSize,
            targetSize: axRect.size,
            setSize: setSize,
            isCrossDisplay: isCrossDisplay
        )

        switch plan {
        case .positionOnly:
            return setWindowPosition(window, axPoint: axRect.origin)
        case .positionThenSize:
            let posOk = setWindowPosition(window, axPoint: axRect.origin)
            let sizeOk = setWindowSize(window, size: axRect.size)
            return posOk || sizeOk
        case .sizePositionSize:
            _ = setWindowSize(window, size: axRect.size)
            let posOk = setWindowPosition(window, axPoint: axRect.origin)
            let sizeOk = setWindowSize(window, size: axRect.size)
            return posOk || sizeOk
        }
    }

    static func isWindowMinimized(_ window: AXUIElement) -> Bool {
        boolAttribute(window, kAXMinimizedAttribute) ?? false
    }

    static func unminimizeWindow(_ window: AXUIElement) {
        AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
    }

    static func raiseWindow(_ window: AXUIElement) {
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
    }

    static func isWindowResizable(_ window: AXUIElement) -> Bool {
        isAttributeSettable(window, kAXSizeAttribute)
    }

    /// Fast single-window WindowServer check (~10µs, zero cross-process AX IPC, no full window-list scan).
    static func isWindowOnScreen(windowID: CGWindowID) -> Bool {
        guard windowID != 0,
              let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, windowID) as? [[String: Any]],
              let info = list.first else {
            return false
        }
        return (info[kCGWindowIsOnscreen as String] as? Bool) == true
    }

    /// Single-pass WindowServer Z-order check verifying both `windowID` and `anchorWindowID` are on screen
    /// and NO unrelated layer-0 app window is sandwiched between them (regardless of whether `windowID` sits
    /// directly above or directly below `anchorWindowID`, since macOS blocks cross-process `order(.below)`).
    static func isWindowAdjacentInZOrder(
        windowID: CGWindowID,
        relativeTo anchorWindowID: CGWindowID,
        anchorOwnerPID: pid_t?
    ) -> Bool {
        guard windowID != 0, anchorWindowID != 0,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }

        let ownPID = getpid()
        var foundFirst = false
        var waitingForID: CGWindowID = 0

        for info in list {
            guard let num = info[kCGWindowNumber as String] as? UInt32 else { continue }
            if !foundFirst {
                if num == anchorWindowID {
                    foundFirst = true
                    waitingForID = windowID
                } else if num == windowID {
                    foundFirst = true
                    waitingForID = anchorWindowID
                }
                continue
            }

            if num == waitingForID {
                return true
            }

            let layer = (info[kCGWindowLayer as String] as? Int) ?? 0
            guard layer == 0 else { continue }
            let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t
            if ownerPID != ownPID && (anchorOwnerPID == nil || ownerPID != anchorOwnerPID) {
                // Another application's normal window sits between anchorWindowID and windowID.
                return false
            }
        }
        return false
    }

    /// Returns true if `windowID` (or another normal window belonging to `ownerPID`) is already
    /// the frontmost layer-0 window on screen, avoiding redundant `AXRaise` / `AXMain` writes.
    static func isWindowFrontmostLayerZero(windowID: CGWindowID, ownerPID: pid_t) -> Bool {
        guard windowID != 0,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        for info in list {
            let layer = (info[kCGWindowLayer as String] as? Int) ?? 0
            guard layer == 0 else { continue }
            if (info[kCGWindowNumber as String] as? UInt32) == windowID {
                return true
            }
            if (info[kCGWindowOwnerPID as String] as? pid_t) == ownerPID {
                continue
            }
            return false
        }
        return false
    }

    /// Returns the front-to-back WindowServer Z-order index (0 = frontmost) for an on-screen window,
    /// or `nil` if the window is not currently on screen.
    static func windowZOrderIndex(windowID: CGWindowID) -> Int? {
        guard windowID != 0,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        for (idx, info) in list.enumerated() {
            if (info[kCGWindowNumber as String] as? UInt32) == windowID {
                return idx
            }
        }
        return nil
    }

    /// Probes whether macOS allows Accessibility queries on a specific target PID.
    /// Returns `.apiDisabled` (-25211) on OS-protected apps (such as Apple Messages / `com.apple.MobileSMS`
    /// on macOS 26/27) even when `AXIsProcessTrusted() == true`.
    static func probeApplicationAXAccess(for pid: pid_t) -> AXError {
        let appElement = makeApplicationElement(pid: pid)
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value)
        if err == .apiDisabled {
            // Double-check against AXMainWindow to distinguish genuine per-app protection from transient states.
            var mainVal: CFTypeRef?
            let mainErr = AXUIElementCopyAttributeValue(appElement, kAXMainWindowAttribute as CFString, &mainVal)
            if mainErr == .apiDisabled {
                return .apiDisabled
            }
            return mainErr
        }
        return err
    }

    static func windows(for pid: pid_t) -> [AXUIElement] {
        let appElement = makeApplicationElement(pid: pid)
        var result: [AXUIElement] = []

        func appendUnique(_ el: AXUIElement) {
            if !result.contains(where: { CFEqual($0, el) }) {
                applyMessagingTimeout(el)
                result.append(el)
            }
        }

        if let raw = copyAttribute(appElement, kAXWindowsAttribute) as? [AXUIElement] {
            for w in raw { appendUnique(w) }
        }
        // Mac Catalyst / Electron fallback: some apps expose their active window via
        // AXMainWindow / AXFocusedWindow / AXChildren even when AXWindows is empty.
        for attr in [kAXMainWindowAttribute, kAXFocusedWindowAttribute] {
            if let candidate = copyAttribute(appElement, attr),
               CFGetTypeID(candidate) == AXUIElementGetTypeID() {
                appendUnique(candidate as! AXUIElement)
            }
        }
        if result.isEmpty,
           let children = copyAttribute(appElement, kAXChildrenAttribute) as? [AXUIElement] {
            for child in children where stringAttribute(child, kAXRoleAttribute) == kAXWindowRole {
                appendUnique(child)
            }
        }
        return result
    }

    /// Ultra-fast single-IPC lookup for the main window right after an app wakes from `hide()` (notably Qt WeChat 4.x).
    /// When `expectedWindowID` is known (e.g. WeChat's stable `CGWindowID`), matches directly via
    /// `kAXFocusedWindowAttribute` / `kAXMainWindowAttribute` / `_AXUIElementGetWindow` without enumerating
    /// window metadata attributes across every auxiliary window.
    static func fastActiveMainWindow(
        for runningApp: NSRunningApplication,
        expectedWindowID: CGWindowID?,
        cachedWindow: AXUIElement?,
        preferredFrame: CGRect?
    ) -> (window: AXUIElement, windowID: CGWindowID?)? {
        let pid = runningApp.processIdentifier
        let appElement = makeApplicationElement(pid: pid)

        func rawWindowID(_ el: AXUIElement) -> CGWindowID? {
            guard let getWin = PrivateWindowSPIs.shared.axUIElementGetWindow else { return nil }
            var wid: CGWindowID = 0
            guard getWin(el, &wid) == .success, wid != 0 else { return nil }
            return wid
        }

        if let expectedWID = expectedWindowID {
            for attr in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
                if let candidate = copyAttribute(appElement, attr),
                   CFGetTypeID(candidate) == AXUIElementGetTypeID() {
                    let el = candidate as! AXUIElement
                    applyMessagingTimeout(el)
                    if rawWindowID(el) == expectedWID {
                        return (el, expectedWID)
                    }
                }
            }
            let allWindows = windows(for: pid)
            for win in allWindows {
                if rawWindowID(win) == expectedWID {
                    return (win, expectedWID)
                }
            }
            if allWindows.isEmpty {
                return nil
            }
            if let found = findMainWindow(for: runningApp, cachedWindow: cachedWindow, preferredFrame: preferredFrame) {
                return (found, cgWindowID(for: found, pid: pid))
            }
            return nil
        }

        if let found = findMainWindow(for: runningApp, cachedWindow: cachedWindow, preferredFrame: preferredFrame) {
            return (found, cgWindowID(for: found, pid: pid))
        }
        return nil
    }

    /// Position-first immediate snap using known WindowServer bounds (`curCocoaFrame`) to avoid redundant
    /// `AXPosition`/`AXSize` read IPCs when racing an unhiding window off its stale coordinates.
    @discardableResult
    static func fastPositionFirstSnap(
        _ window: AXUIElement,
        cocoaRect: CGRect,
        curCocoaFrame: CGRect?,
        isCrossDisplay: Bool
    ) -> Bool {
        let axRect = cocoaToAX(cocoaRect)
        let sameSize: Bool = curCocoaFrame.map {
            abs($0.width - cocoaRect.width) <= 1.0 && abs($0.height - cocoaRect.height) <= 1.0
        } ?? false

        if !isCrossDisplay && sameSize {
            return setWindowPosition(window, axPoint: axRect.origin)
        }

        // Move OFF the old coordinates on IPC #1 immediately, then enforce size (and re-assert cross-display alignment).
        let posOk = setWindowPosition(window, axPoint: axRect.origin)
        let sizeOk = setWindowSize(window, size: axRect.size)
        if isCrossDisplay {
            let posOk2 = setWindowPosition(window, axPoint: axRect.origin)
            let sizeOk2 = setWindowSize(window, size: axRect.size)
            return posOk || sizeOk || posOk2 || sizeOk2
        }
        return posOk || sizeOk
    }

    // MARK: - Smart Main Window Selection

    private static let auxiliaryTitleKeywords: [String] = [
        "图片", "照片", "视频", "语音通话", "视频通话", "通话",
        "朋友圈", "小程序", "偏好设置", "设置", "关于", "搜索",
        "看一看", "搜一搜", "视频号", "文件传输", "截图",
        "media viewer", "image viewer", "preferences", "settings",
        "about ", "call", "quick look", "preview", "update"
    ]

    /// Picks the primary chat window for a running application, avoiding popups, image viewers, and tiny helpers.
    static func findMainWindow(
        for runningApp: NSRunningApplication,
        cachedWindow: AXUIElement?,
        preferredFrame: CGRect?
    ) -> AXUIElement? {
        let allWindows = windows(for: runningApp.processIdentifier)
        guard !allWindows.isEmpty else { return nil }

        // If our cached main window is still alive and in the app's window list, keep using it
        // unless it was replaced by a larger resizable main window (e.g., after QR login completes).
        if let cached = cachedWindow,
           allWindows.contains(where: { CFEqual($0, cached) }) {
            let cachedResizable = isWindowResizable(cached)
            if let size = windowSize(cached), size.width >= 320, size.height >= 260, cachedResizable {
                return cached
            }
        }

        let appNameLower = (runningApp.localizedName ?? "").lowercased()
        let bundleLower = (runningApp.bundleIdentifier ?? "").lowercased()

        var bestWindow: AXUIElement?
        var bestScore: Int = Int.min

        for win in allWindows {
            let role = stringAttribute(win, kAXRoleAttribute) ?? ""
            if !role.isEmpty && role != kAXWindowRole {
                continue
            }

            guard let size = windowSize(win) else { continue }
            // Skip invisible / tiny helper windows (status popovers, Electron hidden windows, etc.)
            if size.width < 220 || size.height < 180 {
                continue
            }

            let subrole = stringAttribute(win, kAXSubroleAttribute) ?? ""
            let title = (stringAttribute(win, kAXTitleAttribute) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let titleLower = title.lowercased()
            let resizable = isWindowResizable(win)
            let minimized = isWindowMinimized(win)

            var score = 0

            // Standard window preferred; note WeCom and Mail on macOS 27 report AXDialog for their main window!
            if subrole == kAXStandardWindowSubrole {
                score += 60
            } else if subrole == kAXDialogSubrole {
                score += (resizable && size.width >= 480 && size.height >= 360) ? 45 : -20
            } else if subrole == kAXSystemDialogSubrole {
                score -= 20
            } else if !subrole.isEmpty {
                score -= 40
            }

            // Resizable windows are almost always the main chat window (vs QR login / alerts)
            if resizable {
                score += 50
            } else {
                score -= 25
            }

            // Slightly prefer non-minimized, though minimized main windows can still be selected & unminimized
            if !minimized {
                score += 15
            }

            // Title matching the app's own name (e.g. "微信", "Weixin", "WeChat", "QQ", "Telegram", "企业微信")
            if !appNameLower.isEmpty && (titleLower == appNameLower || titleLower.contains(appNameLower)) {
                score += 90
            }
            if bundleLower.contains("wechat") && (titleLower.contains("微信") || titleLower.contains("wechat") || titleLower.contains("weixin")) {
                score += 90
            } else if bundleLower.contains("wework") && (titleLower.contains("企业微信") || titleLower.contains("wecom") || titleLower.contains("wework")) {
                score += 90
            } else if bundleLower.contains("telegram") && titleLower.contains("telegram") {
                score += 90
            } else if bundleLower.contains("tencent.qq") && (titleLower == "qq" || titleLower.hasPrefix("qq")) {
                score += 90
            }

            // Penalize known auxiliary/popup windows
            if auxiliaryTitleKeywords.contains(where: { titleLower.contains($0) }) {
                score -= 110
            }

            // Favor larger windows (main chat windows are typically >= 600x480)
            let area = size.width * size.height
            if size.width >= 550 && size.height >= 420 {
                score += 35
            }
            score += min(40, Int(area / 35_000))

            // Slight bonus if already near the preferred workspace frame
            if let preferred = preferredFrame, let cocoaFrame = windowCocoaFrame(win) {
                let dx = abs(cocoaFrame.origin.x - preferred.origin.x)
                let dy = abs(cocoaFrame.origin.y - preferred.origin.y)
                if dx < 40 && dy < 40 {
                    score += 20
                }
            }

            if score > bestScore {
                bestScore = score
                bestWindow = win
            }
        }

        return bestWindow
    }
}
