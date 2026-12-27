import AppKit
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
            onPointerDown?()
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

        let panel = SidebarPanel(
            contentRect: initialFrame,
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView, .resizable, .miniaturizable],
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
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.level = .normal
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.collectionBehavior = [.managed, .participatesInCycle]
        panel.tabbingMode = .disallowed

        // Hide default macOS titlebar buttons; SidebarView renders compact centered traffic lights for narrow width.
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true

        let visualEffect = NSVisualEffectView(frame: NSRect(origin: .zero, size: initialFrame.size))
        visualEffect.material = .popover
        visualEffect.blendingMode = .behindWindow
        visualEffect.state = .active
        visualEffect.autoresizingMask = [.width, .height]

        let rootView = SidebarView(
            orchestrator: orchestrator,
            store: store,
            badgeMonitor: badgeMonitor,
            onOpenAppPicker: onOpenAppPicker,
            onOpenSettings: onOpenSettings
        )
        let hostingView = FirstMouseHostingView(rootView: rootView)
        hostingView.safeAreaRegions = []
        hostingView.frame = visualEffect.bounds
        hostingView.autoresizingMask = [.width, .height]
        visualEffect.addSubview(hostingView)

        panel.contentView = visualEffect
        updateSizeConstraints()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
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

    /// Raises the sidebar directly alongside the active chat app WITHOUT activating ChatDeck,
    /// stealing keyboard focus, or jumping above the active app's window / IME candidate panel.
    func orderBesideActiveApp(relativeTo activeWindowID: CGWindowID? = nil, activePID: pid_t? = nil) {
        updateSizeConstraints()
        guard !panel.isMiniaturized else { return }

        if let activeWID = activeWindowID, activeWID != 0 {
            let panelWID = CGWindowID(max(0, panel.windowNumber))
            if panel.isVisible,
               panelWID != 0,
               AccessibilityHelper.isWindowDirectlyBehind(
                   windowID: panelWID,
                   relativeTo: activeWID,
                   anchorOwnerPID: activePID
               ) {
                // Already cleanly stacked immediately behind the active chat window — skip redundant WindowServer call.
                return
            }

            panel.order(.below, relativeTo: Int(activeWID))

            // Verify cross-process relative ordering succeeded (handles Spaces/first-show edge cases);
            // fallback is still focus-safe because `SidebarPanel.canBecomeKey == false`.
            let postPanelWID = CGWindowID(max(0, panel.windowNumber))
            if !panel.isVisible
                || postPanelWID == 0
                || !AccessibilityHelper.isWindowDirectlyBehind(
                    windowID: postPanelWID,
                    relativeTo: activeWID,
                    anchorOwnerPID: activePID
                ) {
                panel.orderFrontRegardless()
            }
            return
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

        let current = panel.frame
        let sameSize = abs(current.size.width - targetFrame.size.width) < 0.5
            && abs(current.size.height - targetFrame.size.height) < 0.5
        let targetCenter = CGPoint(x: targetFrame.midX, y: targetFrame.midY)
        let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(targetCenter) })
        let crossingScreens = (targetScreen != nil && panel.screen != nil && targetScreen != panel.screen)

        if sameSize && !crossingScreens {
            if abs(current.origin.x - targetFrame.origin.x) >= 0.25
                || abs(current.origin.y - targetFrame.origin.y) >= 0.25 {
                panel.setFrameOrigin(targetFrame.origin)
            }
        } else {
            panel.setFrame(targetFrame, display: crossingScreens, animate: false)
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
