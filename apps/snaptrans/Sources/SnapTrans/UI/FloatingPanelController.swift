import AppKit
import SwiftUI

final class KeyableFloatingPanel: NSPanel {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onEscape?()
            return
        }
        super.keyDown(with: event)
    }
}

@MainActor
final class FloatingPanelController: NSObject, NSWindowDelegate {
    private let state: AppState
    private var panel: KeyableFloatingPanel?
    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?

    init(state: AppState) {
        self.state = state
        super.init()
    }

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    func showNearCursor() {
        let p = ensurePanel()
        let panelSize = p.frame.size

        if !(p.isVisible && state.isPinned) {
            let mouse = NSEvent.mouseLocation
            let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
            let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

            var originX = mouse.x - panelSize.width * 0.5
            var originY = mouse.y - panelSize.height - 18

            if originY < visible.minY + 14 {
                originY = mouse.y + 20
            }
            originX = min(max(originX, visible.minX + 14), visible.maxX - panelSize.width - 14)
            originY = min(max(originY, visible.minY + 14), visible.maxY - panelSize.height - 14)

            p.setFrameOrigin(NSPoint(x: round(originX), y: round(originY)))
        }

        p.alphaValue = 0
        p.orderFrontRegardless()
        p.makeKey()
        NSApp.activate(ignoringOtherApps: true)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            p.animator().alphaValue = 1
        }
        installMonitors()
    }

    func dismiss() {
        removeMonitors()
        guard let p = panel, p.isVisible else { return }
        p.orderOut(nil)
        state.clearEphemeralMediaOnDismiss()
    }

    private func ensurePanel() -> KeyableFloatingPanel {
        if let existing = panel { return existing }

        let p = KeyableFloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 468, height: 410),
            styleMask: [.borderless, .nonactivatingPanel, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.isMovableByWindowBackground = true
        p.minSize = NSSize(width: 390, height: 270)
        p.maxSize = NSSize(width: 760, height: 760)
        p.delegate = self
        p.onEscape = { [weak self] in self?.dismiss() }

        // Native NSVisualEffectView (.popover) for genuine crisp Apple vibrancy without washed-out double layers
        let effectView = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 468, height: 410))
        effectView.material = .popover
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 16
        effectView.layer?.cornerCurve = .continuous
        effectView.layer?.masksToBounds = true
        effectView.autoresizingMask = [.width, .height]

        let rootView = TranslatorPopupView(
            state: state,
            onClose: { [weak self] in self?.dismiss() },
            onOpenSettings: { [weak self] in
                if self?.state.isPinned == false {
                    self?.dismiss()
                }
                self?.state.onOpenSettings?()
            }
        )
        let hosting = NSHostingController(rootView: rootView)
        hosting.view.frame = effectView.bounds
        hosting.view.autoresizingMask = [.width, .height]
        hosting.view.wantsLayer = true
        hosting.view.layer?.backgroundColor = NSColor.clear.cgColor
        effectView.addSubview(hosting.view)

        p.contentView = effectView
        self.panel = p
        return p
    }

    private func installMonitors() {
        removeMonitors()
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.state.isPinned else { return }
                self.dismiss()
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel?.isKeyWindow == true else { return event }
            if event.keyCode == 53 { // Escape
                self.dismiss()
                return nil
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if event.keyCode == 36 && flags == .command {
                self.state.retranslate(forceVisionDirect: false)
                return nil
            }
            if event.keyCode == 8 && flags == [.command, .shift] {
                self.state.copyPrimaryResult()
                return nil
            }
            return event
        }
    }

    private func removeMonitors() {
        if let m = globalClickMonitor {
            NSEvent.removeMonitor(m)
            globalClickMonitor = nil
        }
        if let m = localKeyMonitor {
            NSEvent.removeMonitor(m)
            localKeyMonitor = nil
        }
    }
}
