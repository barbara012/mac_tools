import AppKit
import SwiftUI

/// Stage placeholder window shown ONLY when the active slot has no visible native chat window
/// (e.g., Accessibility onboarding, app not launched yet, launching spinner, window closed, or detached).
@MainActor
final class StageWindowController: NSWindowController, NSWindowDelegate {
    private let stageWindow: NSWindow
    private var isProgrammaticFrameUpdate: Bool = false

    var isInLiveResize: Bool {
        stageWindow.inLiveResize
    }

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

    @discardableResult
    func fastUpdateFrame(_ targetFrame: CGRect, display: Bool = false) -> CGRect {
        isProgrammaticFrameUpdate = true
        defer { isProgrammaticFrameUpdate = false }

        let current = stageWindow.frame
        let sameSize = abs(current.size.width - targetFrame.size.width) < 0.5
            && abs(current.size.height - targetFrame.size.height) < 0.5
        if sameSize {
            if abs(current.origin.x - targetFrame.origin.x) >= 0.25
                || abs(current.origin.y - targetFrame.origin.y) >= 0.25 {
                stageWindow.setFrameOrigin(targetFrame.origin)
            }
        } else {
            stageWindow.setFrame(targetFrame, display: display, animate: false)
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
        guard !isProgrammaticFrameUpdate else { return }
        WindowOrchestrator.shared.handleStageFrameChanged(stageWindow.frame)
    }

    func windowDidResize(_ notification: Notification) {
        guard !isProgrammaticFrameUpdate else { return }
        WindowOrchestrator.shared.handleStageFrameChanged(stageWindow.frame)
    }
}
