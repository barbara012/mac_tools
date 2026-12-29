import AppKit
import SwiftUI

final class StageWindow: NSWindow {
    /// Stage only hosts status/onboarding buttons (no text fields); never steal keyboard focus
    /// from an active chat app even if shown briefly.
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Set to true while ChatDeck programmatically aligns the stage window so macOS doesn't silently clamp it
    /// to a different frame than the sidebar near menu bars or multi-monitor seams.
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

/// Stage placeholder window shown ONLY when the active slot has no visible native chat window
/// (e.g., Accessibility onboarding, app not launched yet, launching spinner, window closed, or detached).
@MainActor
final class StageWindowController: NSWindowController, NSWindowDelegate {
    private let stageWindow: StageWindow

    var isInLiveResize: Bool {
        stageWindow.inLiveResize
    }

    init(orchestrator: WindowOrchestrator, onOpenAppPicker: @escaping () -> Void) {
        let initialFrame = orchestrator.contentFrame

        let win = StageWindow(
            contentRect: initialFrame,
            styleMask: [.titled, .fullSizeContentView, .resizable],
            backing: .buffered,
            defer: false
        )
        self.stageWindow = win
        super.init(window: win)

        win.delegate = self
        win.onPointerDown = {
            WindowOrchestrator.shared.handleOwnWindowPointerDown(isStage: true)
        }
        win.onPointerUp = {
            WindowOrchestrator.shared.handleOwnWindowPointerUp(isStage: true)
        }
        win.title = "ChatDeck"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = true
        win.isReleasedWhenClosed = false
        win.isRestorable = false
        win.level = .normal
        win.collectionBehavior = [.managed, .ignoresCycle]
        win.tabbingMode = .disallowed
        win.minSize = NSSize(width: AppSettings.minimumContentWidth, height: AppSettings.minimumHeight)

        win.standardWindowButton(.closeButton)?.isHidden = true
        win.standardWindowButton(.miniaturizeButton)?.isHidden = true
        win.standardWindowButton(.zoomButton)?.isHidden = true

        let visualEffect = NSVisualEffectView(frame: NSRect(origin: .zero, size: initialFrame.size))
        visualEffect.material = .popover
        visualEffect.blendingMode = .behindWindow
        visualEffect.state = .active
        visualEffect.autoresizingMask = [.width, .height]

        let rootView = StageView(orchestrator: orchestrator, onOpenAppPicker: onOpenAppPicker)
        let hostingView = FirstMouseHostingView(rootView: rootView)
        hostingView.safeAreaRegions = []
        hostingView.frame = visualEffect.bounds
        hostingView.autoresizingMask = [.width, .height]
        visualEffect.addSubview(hostingView)

        win.contentView = visualEffect
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func orderBesideSidebar() {
        stageWindow.orderFrontRegardless()
    }

    @discardableResult
    func fastUpdateFrame(_ targetFrame: CGRect, display: Bool = false) -> CGRect {
        stageWindow.isProgrammaticFrameUpdate = true
        defer { stageWindow.isProgrammaticFrameUpdate = false }

        let current = stageWindow.frame
        let sameSize = abs(current.size.width - targetFrame.size.width) < 0.5
            && abs(current.size.height - targetFrame.size.height) < 0.5
        let targetCenter = CGPoint(x: targetFrame.midX, y: targetFrame.midY)
        let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(targetCenter) })
        let crossingScreens = (targetScreen != nil && stageWindow.screen != nil && targetScreen != stageWindow.screen)

        if sameSize && !crossingScreens {
            if abs(current.origin.x - targetFrame.origin.x) >= 0.25
                || abs(current.origin.y - targetFrame.origin.y) >= 0.25 {
                stageWindow.setFrameOrigin(targetFrame.origin)
            }
        } else {
            stageWindow.setFrame(targetFrame, display: display || crossingScreens, animate: false)
            if crossingScreens && stageWindow.isVisible && !stageWindow.isMiniaturized {
                stageWindow.orderFrontRegardless()
            }
        }
        return stageWindow.frame
    }

    // MARK: - NSWindowDelegate

    func windowWillStartLiveResize(_ notification: Notification) {
        WindowOrchestrator.shared.handleStageWillStartLiveResize()
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        WindowOrchestrator.shared.handleStageDidEndLiveResize()
    }

    func windowDidMove(_ notification: Notification) {
        guard !stageWindow.isProgrammaticFrameUpdate else { return }
        WindowOrchestrator.shared.handleStageFrameChanged(stageWindow.frame)
    }

    func windowDidResize(_ notification: Notification) {
        guard !stageWindow.isProgrammaticFrameUpdate else { return }
        WindowOrchestrator.shared.handleStageFrameChanged(stageWindow.frame)
    }
}
