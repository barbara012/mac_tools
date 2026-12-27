import AppKit
import IcedAmericanoCore
import Observation
import SwiftUI

@MainActor
final class MenuBarController: NSObject, NSPopoverDelegate {
    private let state: AppState
    private let onOpenDashboard: () -> Void
    private let onQuit: () -> Void

    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private let flyoutModel = MenuBarFlyoutModel()
    private var flyoutPanel: NSPanel?
    private var flyoutHosting: NSHostingController<PolicyFlyoutPanelView>?

    private var globalClickMonitor: Any?
    private var localEventMonitor: Any?
    private var resignObserver: NSObjectProtocol?

    // Cached AppKit styling objects to avoid per-second allocations in status bar redraws!
    private let runningIcon: NSImage?
    private let stoppedIcon: NSImage?
    private let speedAttributes: [NSAttributedString.Key: Any]
    private var lastRenderedRunning: Bool?
    private var lastRenderedShowingSpeed: Bool?
    private var lastRenderedSpeedText: String?

    init(state: AppState, onOpenDashboard: @escaping () -> Void, onQuit: @escaping () -> Void) {
        self.state = state
        self.onOpenDashboard = onOpenDashboard
        self.onQuit = onQuit

        let symCfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        let rImg = NSImage(systemSymbolName: "cup.and.saucer.fill", accessibilityDescription: "冰美式")?.withSymbolConfiguration(symCfg)
        rImg?.isTemplate = true
        self.runningIcon = rImg
        let sImg = NSImage(systemSymbolName: "cup.and.saucer", accessibilityDescription: "冰美式")?.withSymbolConfiguration(symCfg)
        sImg?.isTemplate = true
        self.stoppedIcon = sImg

        let para = NSMutableParagraphStyle()
        para.alignment = .right
        para.lineSpacing = -2
        para.maximumLineHeight = 9.5
        self.speedAttributes = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .medium),
            .paragraphStyle: para,
            .baselineOffset: -4.0
        ]

        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.popover = NSPopover()
        super.init()

        // Use .applicationDefined so clicking inside our left cascading flyout NSPanel never dismisses the main popover!
        popover.behavior = .applicationDefined
        popover.animates = true
        popover.delegate = self

        // Do NOT eagerly mount MenuBarPopoverView here: mounting on demand & releasing on close
        // keeps closed menu-bar CPU strictly 0.00% and eliminates hidden SwiftUI layout passes!

        if let btn = statusItem.button {
            btn.target = self
            btn.action = #selector(handleStatusBarClick(_:))
            btn.sendAction(on: [.leftMouseUp, .rightMouseUp])
            btn.imagePosition = .imageOnly
        }

        renderStatusBar()
        observeState()
    }

    private func observeState() {
        withObservationTracking {
            let running = state.runState == .running
            let showSpeed = state.settings.showMenuBarSpeed
            if running && showSpeed {
                _ = state.currentTraffic
            }
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.renderStatusBar()
                self.observeState()
            }
        }
    }

    private func renderStatusBar() {
        guard let btn = statusItem.button else { return }

        let running = state.isRunning
        if lastRenderedRunning != running {
            btn.image = running ? runningIcon : stoppedIcon
            btn.alphaValue = running ? 1.0 : 0.65
            lastRenderedRunning = running
        }

        let showSpeed = running && state.settings.showMenuBarSpeed
        if lastRenderedShowingSpeed != showSpeed {
            lastRenderedShowingSpeed = showSpeed
            // Fixed statusItem length eliminates per-second AppKit multi-display menu bar
            // replicant window frame resizes (_updateReplicantsUnlessMenuIsTracking:)!
            statusItem.length = showSpeed ? 76 : NSStatusItem.squareLength
            btn.imagePosition = showSpeed ? .imageLeading : .imageOnly
            if !showSpeed {
                lastRenderedSpeedText = nil
                btn.attributedTitle = NSAttributedString(string: "")
            }
        }

        guard showSpeed else { return }

        let desiredText = " ↑\(Formatters.formatCompactSpeed(state.currentTraffic.upBytesPerSec))\n ↓\(Formatters.formatCompactSpeed(state.currentTraffic.downBytesPerSec))"
        if desiredText != lastRenderedSpeedText {
            lastRenderedSpeedText = desiredText
            btn.attributedTitle = NSAttributedString(string: desiredText, attributes: speedAttributes)
        }
    }

    @objc private func handleStatusBarClick(_ sender: Any?) {
        guard let event = NSApp.currentEvent else {
            togglePopover()
            return
        }
        if event.type == .rightMouseUp {
            showContextMenu()
        } else {
            togglePopover()
        }
    }

    private func ensurePopoverContent() {
        if popover.contentViewController != nil { return }
        let hosting = NSHostingController(
            rootView: MenuBarPopoverView(
                state: state,
                flyout: flyoutModel,
                onSelectGroupForFlyout: { [weak self] groupName in
                    self?.setFlyoutGroup(groupName)
                },
                onOpenDashboard: { [weak self] in
                    self?.closePopover()
                    self?.onOpenDashboard()
                },
                onQuit: { [weak self] in
                    self?.closePopover()
                    self?.onQuit()
                }
            )
        )
        hosting.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hosting
    }

    private func preferredAppearance() -> NSAppearance? {
        switch state.settings.themeMode {
        case .dark: return NSAppearance(named: .darkAqua)
        case .light: return NSAppearance(named: .aqua)
        case .system: return nil
        }
    }

    func togglePopover() {
        if popover.isShown {
            closePopover()
        } else if let btn = statusItem.button {
            flyoutModel.activeGroupName = nil
            state.isMenuPopoverOpen = true
            ensurePopoverContent()
            popover.appearance = preferredAppearance()
            popover.show(relativeTo: btn.bounds, of: btn, preferredEdge: .minY)
            if let popWin = popover.contentViewController?.view.window {
                popWin.makeKey()
            }
            startDismissMonitors()
        }
    }

    func closePopover() {
        hideFlyoutPanel()
        flyoutModel.activeGroupName = nil
        if popover.isShown {
            popover.performClose(nil)
        } else {
            popover.contentViewController = nil
        }
        state.isMenuPopoverOpen = false
        stopDismissMonitors()
    }

    func popoverDidClose(_ notification: Notification) {
        hideFlyoutPanel()
        flyoutModel.activeGroupName = nil
        popover.contentViewController = nil
        state.isMenuPopoverOpen = false
        stopDismissMonitors()
    }

    // MARK: - Left Cascading Liquid Glass Flyout Panel

    private func setFlyoutGroup(_ groupName: String?) {
        flyoutModel.activeGroupName = groupName
        guard groupName != nil else {
            hideFlyoutPanel()
            return
        }
        showOrRepositionFlyoutPanel()
    }

    private func showOrRepositionFlyoutPanel() {
        guard popover.isShown,
              let popWindow = popover.contentViewController?.view.window else { return }

        let panel = ensureFlyoutPanel()
        panel.appearance = preferredAppearance()
        let popFrame = popWindow.frame
        let screenFrame = (popWindow.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let panelWidth: CGFloat = 316
        let desiredHeight = min(max(popFrame.height, 420), min(580, screenFrame.height - 24))
        let gap: CGFloat = 6

        // Default: dock cleanly to the LEFT of the main popover (matching Surge's iconic cascading layout!)
        var originX = popFrame.minX - gap - panelWidth
        if originX < screenFrame.minX + 8 {
            originX = min(popFrame.maxX + gap, screenFrame.maxX - panelWidth - 8)
        }
        var originY = popFrame.maxY - desiredHeight
        if originY < screenFrame.minY + 8 {
            originY = screenFrame.minY + 8
        }

        panel.setFrame(NSRect(x: originX, y: originY, width: panelWidth, height: desiredHeight), display: true)

        if panel.parent !== popWindow {
            panel.parent?.removeChildWindow(panel)
            popWindow.addChildWindow(panel, ordered: .above)
        }
        panel.orderFront(nil)
    }

    private func ensureFlyoutPanel() -> NSPanel {
        if let existing = flyoutPanel { return existing }

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 316, height: 480),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.acceptsMouseMovedEvents = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false

        let hosting = NSHostingController(
            rootView: PolicyFlyoutPanelView(
                state: state,
                flyout: flyoutModel,
                onCloseFlyout: { [weak self] in self?.setFlyoutGroup(nil) }
            )
        )
        self.flyoutHosting = hosting
        hosting.view.frame = NSRect(x: 0, y: 0, width: 316, height: 480)
        hosting.view.autoresizingMask = [.width, .height]
        hosting.view.wantsLayer = true
        hosting.view.layer?.cornerRadius = 14
        hosting.view.layer?.cornerCurve = .continuous
        hosting.view.layer?.masksToBounds = true
        hosting.view.layer?.backgroundColor = NSColor.clear.cgColor

        panel.contentView = hosting.view
        self.flyoutPanel = panel
        return panel
    }

    private func hideFlyoutPanel() {
        if let panel = flyoutPanel {
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
        }
        // Release flyout panel & hosting controller when hidden so closed popovers retain 0 bytes!
        flyoutPanel = nil
        flyoutHosting = nil
    }

    // MARK: - Smart Outside-Click & Escape Dismissal

    private func startDismissMonitors() {
        stopDismissMonitors()

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.closePopover()
            }
        }

        localEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self, self.popover.isShown else { return event }
            if event.type == .keyDown && event.keyCode == 53 { // Escape
                if self.flyoutModel.activeGroupName != nil {
                    self.setFlyoutGroup(nil)
                } else {
                    self.closePopover()
                }
                return nil
            }
            if event.type == .leftMouseDown || event.type == .rightMouseDown {
                let win = event.window
                let popWin = self.popover.contentViewController?.view.window
                let btnWin = self.statusItem.button?.window
                let isInsidePopover = (win != nil && win === popWin)
                let isInsideFlyout = (win != nil && self.flyoutPanel != nil && win === self.flyoutPanel)
                let isStatusBtn = (win != nil && win === btnWin)
                // Allow clicks inside popover, inside left flyout, or on native Menu popups (NSMenuWindow)
                let isPopupMenu = (win?.className.contains("Menu") ?? false) || (win?.level == .popUpMenu && win !== self.flyoutPanel)
                if !isInsidePopover && !isInsideFlyout && !isStatusBtn && !isPopupMenu {
                    self.closePopover()
                }
            }
            return event
        }

        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.closePopover()
            }
        }
    }

    private func stopDismissMonitors() {
        if let m = globalClickMonitor {
            NSEvent.removeMonitor(m)
            globalClickMonitor = nil
        }
        if let m = localEventMonitor {
            NSEvent.removeMonitor(m)
            localEventMonitor = nil
        }
        if let obs = resignObserver {
            NotificationCenter.default.removeObserver(obs)
            resignObserver = nil
        }
    }

    // MARK: - Right-Click Quick Context Menu

    private func showContextMenu() {
        closePopover()
        let menu = NSMenu()
        let toggleItem = NSMenuItem(
            title: state.isRunning ? "停止冰美式" : "启动冰美式",
            action: #selector(menuToggleStartStop),
            keyEquivalent: ""
        )
        toggleItem.target = self
        menu.addItem(toggleItem)
        menu.addItem(.separator())

        for mode in OutboundMode.allCases {
            let item = NSMenuItem(title: mode.label, action: #selector(menuSelectMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.state = (state.settings.outboundMode == mode) ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())

        let sysItem = NSMenuItem(title: "系统代理", action: #selector(menuToggleSystemProxy), keyEquivalent: "")
        sysItem.target = self
        sysItem.state = state.settings.systemProxyEnabled ? .on : .off
        menu.addItem(sysItem)

        let tunItem = NSMenuItem(title: "增强模式 (TUN)", action: #selector(menuToggleEnhanced), keyEquivalent: "")
        tunItem.target = self
        tunItem.state = state.settings.enhancedModeEnabled ? .on : .off
        menu.addItem(tunItem)

        menu.addItem(.separator())

        let termItem = NSMenuItem(title: "复制终端代理命令", action: #selector(menuCopyTerminal), keyEquivalent: "")
        termItem.target = self
        menu.addItem(termItem)

        let openItem = NSMenuItem(title: "打开主界面", action: #selector(menuOpenDashboard), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出冰美式", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuToggleStartStop() { state.toggleStartStop() }
    @objc private func menuSelectMode(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let mode = OutboundMode(rawValue: raw) {
            state.setOutboundMode(mode)
        }
    }
    @objc private func menuToggleSystemProxy() { state.setSystemProxyEnabled(!state.settings.systemProxyEnabled) }
    @objc private func menuToggleEnhanced() { state.setEnhancedModeEnabled(!state.settings.enhancedModeEnabled) }
    @objc private func menuCopyTerminal() { state.copyTerminalProxyCommand() }
    @objc private func menuOpenDashboard() { onOpenDashboard() }
    @objc private func menuQuit() { onQuit() }
}
