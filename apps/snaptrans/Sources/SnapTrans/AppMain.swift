import AppKit
import SnapTransCore
import SwiftUI

@main
struct SnapTransLauncher {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate {
    private var state: AppState!
    private var panelController: FloatingPanelController!
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let bundleId = Bundle.main.bundleIdentifier ?? "com.snaptrans.mac"
        let myPid = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
            .filter { $0.processIdentifier != myPid }
        if !others.isEmpty {
            NSApp.terminate(nil)
            return
        }

        setupMainMenu()

        let appState = AppState()
        self.state = appState
        let panelCtrl = FloatingPanelController(state: appState)
        self.panelController = panelCtrl

        appState.onShowPopupNearCursor = { [weak panelCtrl] in
            panelCtrl?.showNearCursor()
        }
        appState.onDismissPopup = { [weak panelCtrl] in
            panelCtrl?.dismiss()
        }
        appState.onOpenSettings = { [weak self] in
            self?.openSettings()
        }

        setupStatusItem()
    }

    func applicationWillTerminate(_ notification: Notification) {
        state?.hotkeys.unregisterAll()
        state?.cancelActiveTranslations()
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let btn = statusItem.button {
            let symCfg = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
            let img = NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "SnapTrans")?.withSymbolConfiguration(symCfg)
            img?.isTemplate = true
            btn.image = img
            btn.action = #selector(toggleMenuPopover)
            btn.target = self
            btn.toolTip = "SnapTrans · 截屏与划词翻译"
        }

        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.delegate = self
        self.popover = pop
    }

    @objc private func toggleMenuPopover() {
        guard let btn = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            // Mount SwiftUI popover lazily on demand & release on close for 0.0% idle CPU
            let hosting = NSHostingController(
                rootView: MenuBarView(
                    state: state,
                    onClosePopover: { [weak self] in self?.popover.performClose(nil) },
                    onOpenSettings: { [weak self] in self?.openSettings() },
                    onQuit: { NSApp.terminate(nil) }
                )
            )
            hosting.sizingOptions = [.preferredContentSize]
            popover.contentViewController = hosting
            popover.show(relativeTo: btn.bounds, of: btn, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
    }

    func openSettings() {
        if let win = settingsWindow {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingController(rootView: SettingsView(state: state))
        let win = NSWindow(contentViewController: hosting)
        win.title = "SnapTrans 设置"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        win.isMovableByWindowBackground = true
        win.isReleasedWhenClosed = false
        win.center()
        win.delegate = self
        win.makeKeyAndOrderFront(nil)
        self.settingsWindow = win
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSWindow) === settingsWindow {
            settingsWindow?.delegate = nil
            settingsWindow = nil
        }
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "设置…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 SnapTrans", action: #selector(menuQuit), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        NSApp.mainMenu = mainMenu
    }

    @objc private func menuOpenSettings() { openSettings() }
    @objc private func menuQuit() { NSApp.terminate(nil) }
}
