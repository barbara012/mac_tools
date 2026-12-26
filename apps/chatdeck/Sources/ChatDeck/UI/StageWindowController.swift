import AppKit
import SwiftUI

/// Stage placeholder window shown ONLY when the active slot has no visible native chat window
/// (e.g., Accessibility onboarding, app not launched yet, launching spinner, window closed, or detached).
@MainActor
final class StageWindowController: NSWindowController, NSWindowDelegate {
    private let stageWindow: NSWindow

    init(orchestrator: WindowOrchestrator, onOpenAppPicker: @escaping () -> Void) {
        let initialFrame = orchestrator.contentFrame

        let win = NSWindow(
            contentRect: initialFrame,
            styleMask: [.titled, .fullSizeContentView, .resizable],
            backing: .buffered,
            defer: false
        )
        self.stageWindow = win
        super.init(window: win)

        win.delegate = self
        win.title = "ChatDeck"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = true
        win.isReleasedWhenClosed = false
        win.level = .normal
        win.collectionBehavior = [.managed, .participatesInCycle]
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

    // MARK: - NSWindowDelegate

    func windowDidMove(_ notification: Notification) {
        WindowOrchestrator.shared.handleStageFrameChanged(stageWindow.frame)
    }

    func windowDidResize(_ notification: Notification) {
        WindowOrchestrator.shared.handleStageFrameChanged(stageWindow.frame)
    }
}
