import AppKit
import ChatDeckCore
import SwiftUI

/// Non-activating sleek sidebar panel that attaches cleanly to the left edge of the active chat app.
/// Never becomes key/main so hovering, clicking, dragging, or reordering can NEVER steal keyboard
/// focus or IME composition state from WeChat / Telegram / QQ.
final class SidebarPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Set to true while ChatDeck programmatically aligns the sidebar so macOS doesn't silently clamp it
    /// to a different frame than the attached chat window (especially near the menu bar or multi-monitor seams).
    var isProgrammaticFrameUpdate: Bool = false
    var onPointerDown: (() -> Void)?
    var onPointerUp: (() -> Void)?

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        if isProgrammaticFrameUpdate {
            return frameRect
        }
        return super.constrainFrameRect(frameRect, to: screen)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            let hit = contentView?.superview?.hitTest(event.locationInWindow)
            if hit?.mouseDownCanMoveWindow ?? true {
                onPointerDown?()
            }
        } else if event.type == .leftMouseUp {
            onPointerUp?()
        }
        super.sendEvent(event)
    }
}

@MainActor
final class SidebarWindowController: NSWindowController, NSWindowDelegate {
    private let panel: SidebarPanel
    private var lastFrameSize: CGSize = .zero
    private var glassSurfaceView: NSView?
    private nonisolated(unsafe) var distributedGlassObservers: [NSObjectProtocol] = []
    private nonisolated(unsafe) var workspaceGlassObservers: [NSObjectProtocol] = []

    var isInLiveResize: Bool {
        panel.inLiveResize
    }

    init(
        orchestrator: WindowOrchestrator,
        store: SettingsStore,
        badgeMonitor: DockBadgeMonitor,
        onOpenAppPicker: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void
    ) {
        let initialFrame = orchestrator.sidebarFrame

        // Borderless non-activating floating panel (matching Apple's macOS Dock architecture):
        // 1. Eliminates `.titled`'s 32pt `NSTitlebarContainerView` WindowServer drag strip so
        //    top header buttons (`⤢` / `×`) receive first-click & hover 100% reliably.
        // 2. Eliminates `.titled` chrome/titlebar backing so `NSGlassEffectView` floats as a
        //    pure curved Liquid Glass capsule without double rims or milky backdrops.
        let panel = SidebarPanel(
            contentRect: initialFrame,
            styleMask: [.nonactivatingPanel, .borderless, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        self.panel = panel
        self.lastFrameSize = initialFrame.size

        super.init(window: panel)

        panel.delegate = self
        panel.onPointerDown = {
            WindowOrchestrator.shared.handleOwnWindowPointerDown(isStage: false)
        }
        panel.onPointerUp = {
            WindowOrchestrator.shared.handleOwnWindowPointerUp(isStage: false)
        }
        panel.title = "ChatDeck"
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.level = .normal
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.collectionBehavior = [.managed, .ignoresCycle]
        panel.tabbingMode = .disallowed

        let rootView = SidebarView(
            orchestrator: orchestrator,
            store: store,
            badgeMonitor: badgeMonitor,
            onOpenAppPicker: onOpenAppPicker,
            onOpenSettings: onOpenSettings
        )
        let hostingView = FirstMouseHostingView(rootView: rootView)
        hostingView.safeAreaRegions = []
        hostingView.frame = NSRect(origin: .zero, size: initialFrame.size)
        hostingView.autoresizingMask = [.width, .height]

        // Native Apple Dock-style Liquid Glass on macOS 26+ (NSGlassEffectView),
        // dynamically tracking macOS System Settings' `NSGlassTintAmount` transparency slider
        // (`.clear` when user sets high transparency, `.regular` when Tinted / Reduce Transparency).
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let glassView = NSGlassEffectView(frame: NSRect(origin: .zero, size: initialFrame.size))
            glassView.cornerRadius = 22
            glassView.autoresizingMask = [.width, .height]
            glassView.contentView = hostingView
            self.glassSurfaceView = glassView
            panel.contentView = glassView
            applySystemGlassStyle()
            installSystemGlassObservers()
        } else {
            panel.contentView = Self.makeLegacyDockGlassContainer(hostingView: hostingView, size: initialFrame.size)
        }
        #else
        panel.contentView = Self.makeLegacyDockGlassContainer(hostingView: hostingView, size: initialFrame.size)
        #endif

        updateSizeConstraints()
    }

    deinit {
        for token in distributedGlassObservers {
            DistributedNotificationCenter.default().removeObserver(token)
        }
        for token in workspaceGlassObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    #if compiler(>=6.2)
    @available(macOS 26.0, *)
    private func applySystemGlassStyle() {
        guard let glassView = glassSurfaceView as? NSGlassEffectView else { return }
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        let tintAmount = (CFPreferencesCopyAppValue("NSGlassTintAmount" as CFString, kCFPreferencesAnyApplication) as? NSNumber)?.doubleValue ?? 0.5

        // Follow macOS System Settings Liquid Glass transparency preference:
        // high transparency (Clear / low NSGlassTintAmount) -> crystal-clear Dock `.clear` glass;
        // Tinted / Reduce Transparency -> standard `.regular` glass.
        if !reduceTransparency && tintAmount < 0.45 {
            glassView.style = .clear
        } else {
            glassView.style = .regular
        }
        panel.invalidateShadow()
    }

    @available(macOS 26.0, *)
    private func installSystemGlassObservers() {
        let refresh: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.applySystemGlassStyle()
            }
        }
        let dnc = DistributedNotificationCenter.default()
        distributedGlassObservers.append(
            dnc.addObserver(forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main, using: refresh)
        )
        distributedGlassObservers.append(
            dnc.addObserver(forName: Notification.Name("AppleColorPreferencesChangedNotification"), object: nil, queue: .main, using: refresh)
        )
        workspaceGlassObservers.append(
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                object: nil,
                queue: .main,
                using: refresh
            )
        )
    }
    #endif

    private static func makeLegacyDockGlassContainer(hostingView: NSView, size: CGSize) -> NSVisualEffectView {
        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 22
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        effect.autoresizingMask = [.width, .height]
        hostingView.frame = effect.bounds
        effect.addSubview(hostingView)
        return effect
    }

    func updateSizeConstraints() {
        let w = WindowOrchestrator.shared.sidebarWidth
        let targetMin = NSSize(width: w, height: AppSettings.minimumHeight)
        let targetMax = NSSize(width: w, height: 10_000)
        if panel.minSize != targetMin {
            panel.minSize = targetMin
        }
        if panel.maxSize != targetMax {
            panel.maxSize = targetMax
        }
    }

    /// Brings the sidebar visibly alongside the active chat app WITHOUT activating ChatDeck,
    /// stealing keyboard focus, or performing redundant WindowServer ordering calls.
    func orderBesideActiveApp(
        relativeTo activeWindowID: CGWindowID? = nil,
        activePID: pid_t? = nil,
        onlyIfFrontmost: Bool = false
    ) {
        updateSizeConstraints()
        guard !panel.isMiniaturized else { return }

        // For delayed/async callers (e.g. post-drag save or background pre-sync), never order the sidebar
        // forward if the user has already switched to a different application.
        if onlyIfFrontmost,
           let activePID,
           let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier,
           frontPID != activePID && frontPID != getpid() {
            return
        }

        if let activeWID = activeWindowID, activeWID != 0 {
            let panelWID = CGWindowID(max(0, panel.windowNumber))
            if panel.isVisible,
               panelWID != 0,
               AccessibilityHelper.isWindowAdjacentInZOrder(
                   windowID: panelWID,
                   relativeTo: activeWID,
                   anchorOwnerPID: activePID
               ) {
                // Already visibly stacked right beside the active chat window with no app between them.
                return
            }
        }

        panel.orderFrontRegardless()
    }

    /// High-frequency frame update optimized for 120Hz live drag tracking:
    /// uses `setFrameOrigin` for same-screen pure translations to avoid synchronous SwiftUI redraw overhead,
    /// and full `setFrame(..., display: true)` + non-activating Space ordering when crossing displays (1x <-> 2x)
    /// so macOS reliably transfers the panel into the destination display's Space without getting clamped.
    @discardableResult
    func fastUpdateFrame(_ targetFrame: CGRect) -> CGRect {
        panel.isProgrammaticFrameUpdate = true
        defer {
            panel.isProgrammaticFrameUpdate = false
            lastFrameSize = panel.frame.size
        }

        let screenFrames = NSScreen.screens.map(\.frame)
        let effectiveTarget = WindowSyncController.visibleSidebarFrame(for: targetFrame, screens: screenFrames)

        let current = panel.frame
        let sameSize = abs(current.size.width - effectiveTarget.size.width) < 0.5
            && abs(current.size.height - effectiveTarget.size.height) < 0.5
        let targetCenter = CGPoint(x: effectiveTarget.midX, y: effectiveTarget.midY)
        let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(targetCenter) })
        let crossingScreens = (targetScreen != nil && panel.screen != nil && targetScreen != panel.screen)

        if sameSize && !crossingScreens {
            if abs(current.origin.x - effectiveTarget.origin.x) >= 0.25
                || abs(current.origin.y - effectiveTarget.origin.y) >= 0.25 {
                panel.setFrameOrigin(effectiveTarget.origin)
            }
        } else {
            panel.setFrame(effectiveTarget, display: crossingScreens, animate: false)
            if crossingScreens && panel.isVisible && !panel.isMiniaturized {
                panel.orderFrontRegardless()
            }
        }
        return panel.frame
    }

    // MARK: - NSWindowDelegate

    func windowWillStartLiveResize(_ notification: Notification) {
        WindowOrchestrator.shared.handleSidebarWillStartLiveResize()
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        WindowOrchestrator.shared.handleSidebarDidEndLiveResize()
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        let lockedWidth = WindowOrchestrator.shared.sidebarWidth
        return NSSize(width: lockedWidth, height: max(AppSettings.minimumHeight, frameSize.height))
    }

    func windowDidMove(_ notification: Notification) {
        guard !panel.isProgrammaticFrameUpdate else { return }
        WindowOrchestrator.shared.handleSidebarFrameChanged(panel.frame, isResize: false)
    }

    func windowDidResize(_ notification: Notification) {
        guard !panel.isProgrammaticFrameUpdate else { return }
        let sizeChanged = abs(panel.frame.height - lastFrameSize.height) > 0.5
        lastFrameSize = panel.frame.size
        WindowOrchestrator.shared.handleSidebarFrameChanged(panel.frame, isResize: sizeChanged)
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        WindowOrchestrator.shared.handleSidebarDeminiaturized()
    }

    func windowDidChangeScreen(_ notification: Notification) {
        WindowOrchestrator.shared.handleSidebarChangedScreen()
    }
}

/// Ensures clicks in the non-activating sidebar register immediately on first click without needing a focus click first.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}
