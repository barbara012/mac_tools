import AppKit
import Combine
import Foundation

@main
@MainActor
final class ChatDeckAppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static let updater = MacToolsUpdater(appID: "chatdeck", appDisplayName: "ChatDeck")

    private var sidebarController: SidebarWindowController?
    private var stageController: StageWindowController?
    private var appPickerController: AppPickerWindowController?
    private var settingsController: SettingsWindowController?
    private var statusItem: NSStatusItem?
    private var statusMenu: NSMenu?
    private var cancellables: Set<AnyCancellable> = []

    static func main() {
        let app = NSApplication.shared
        let delegate = ChatDeckAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()

        let store = SettingsStore.shared
        let orchestrator = WindowOrchestrator.shared
        let badgeMonitor = DockBadgeMonitor.shared

        let sidebar = SidebarWindowController(
            orchestrator: orchestrator,
            store: store,
            badgeMonitor: badgeMonitor,
            onOpenAppPicker: { [weak self] in self?.openAppPicker() },
            onOpenSettings: { [weak self] in self?.openSettings() }
        )
        let stage = StageWindowController(
            orchestrator: orchestrator,
            onOpenAppPicker: { [weak self] in self?.openAppPicker() }
        )

        self.sidebarController = sidebar
        self.stageController = stage
        orchestrator.sidebarController = sidebar
        orchestrator.stageController = stage

        setupStatusItemObserver()
        orchestrator.start()
        Self.updater.beforeTerminate = {
            WindowOrchestrator.shared.prepareForTermination()
        }
        Self.updater.scheduleAutomaticCheck()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        WindowOrchestrator.shared.showWorkspace()
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        WindowOrchestrator.shared.handleChatDeckBecameActive()
    }

    func applicationWillTerminate(_ notification: Notification) {
        WindowOrchestrator.shared.prepareForTermination()
    }

    // MARK: - Auxiliary Windows

    @objc func openAppPicker() {
        if appPickerController == nil {
            appPickerController = AppPickerWindowController(
                store: SettingsStore.shared,
                orchestrator: WindowOrchestrator.shared
            )
        }
        appPickerController?.present()
    }

    @objc func openSettings() {
        if settingsController == nil {
            settingsController = SettingsWindowController(
                store: SettingsStore.shared,
                orchestrator: WindowOrchestrator.shared,
                onOpenAppPicker: { [weak self] in self?.openAppPicker() }
            )
        }
        settingsController?.present()
    }

    // MARK: - Menu Bar Status Item

    private func setupStatusItemObserver() {
        updateStatusItemVisibility(SettingsStore.shared.settings.showMenuBarIcon)

        SettingsStore.shared.$settings
            .map(\.showMenuBarIcon)
            .removeDuplicates()
            .sink { [weak self] show in
                self?.updateStatusItemVisibility(show)
            }
            .store(in: &cancellables)
    }

    private func updateStatusItemVisibility(_ visible: Bool) {
        if visible {
            if statusItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                if let btn = item.button {
                    btn.image = NSImage(systemSymbolName: "rectangle.split.2x1.fill", accessibilityDescription: "ChatDeck")
                    btn.image?.isTemplate = true
                }
                let menu = NSMenu()
                menu.delegate = self
                item.menu = menu
                statusMenu = menu
                statusItem = item
            }
        } else {
            if let item = statusItem {
                NSStatusBar.system.removeStatusItem(item)
                statusItem = nil
                statusMenu = nil
            }
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusMenu else { return }
        populateStatusItemMenu(menu)
    }

    private func populateStatusItemMenu(_ menu: NSMenu) {
        menu.removeAllItems()

        let toggleItem = NSMenuItem(title: "显示 / 隐藏工作台", action: #selector(menuToggleWorkspace), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        menu.addItem(.separator())

        let apps = SettingsStore.shared.apps
        let badges = DockBadgeMonitor.shared.badgesByBundleID
        for (idx, app) in apps.enumerated() {
            var title = app.displayName
            if let badge = badges[app.bundleIdentifier], !badge.isEmpty {
                title += "  (\(badge))"
            }
            let item = NSMenuItem(title: title, action: #selector(menuSelectApp(_:)), keyEquivalent: idx < 9 ? "\(idx + 1)" : "")
            item.keyEquivalentModifierMask = []
            item.tag = idx
            item.target = self
            // Copy before resizing so we NEVER mutate AppIconCache.shared's cached NSImage in place!
            let cachedIcon = app.loadIcon()
            let menuIcon = (cachedIcon.copy() as? NSImage) ?? cachedIcon
            menuIcon.size = NSSize(width: 16, height: 16)
            item.image = menuIcon
            menu.addItem(item)
        }

        menu.addItem(.separator())

        let addItem = NSMenuItem(title: "添加更多应用…", action: #selector(openAppPicker), keyEquivalent: "")
        addItem.target = self
        menu.addItem(addItem)

        let realignItem = NSMenuItem(title: "重新对齐当前窗口", action: #selector(menuRealign), keyEquivalent: "")
        realignItem.target = self
        menu.addItem(realignItem)

        let resetPosItem = NSMenuItem(title: "居中重置窗口位置", action: #selector(menuResetPosition), keyEquivalent: "")
        resetPosItem.target = self
        menu.addItem(resetPosItem)

        let settingsItem = NSMenuItem(title: "偏好设置…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let updateItem = NSMenuItem(title: "检查更新…", action: #selector(checkForUpdates), keyEquivalent: "")
        updateItem.target = self
        menu.addItem(updateItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 ChatDeck", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quitItem)
    }

    // MARK: - Main Application Menu

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App Menu
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu(title: "ChatDeck")
        appMenu.addItem(withTitle: "关于 ChatDeck", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let prefs = NSMenuItem(title: "偏好设置…", action: #selector(openSettings), keyEquivalent: ",")
        prefs.target = self
        appMenu.addItem(prefs)
        let updateMenuItem = NSMenuItem(title: "检查更新…", action: #selector(checkForUpdates), keyEquivalent: "")
        updateMenuItem.target = self
        appMenu.addItem(updateMenuItem)
        appMenu.addItem(.separator())
        let hideItem = NSMenuItem(title: "隐藏工作台", action: #selector(menuHideWorkspace), keyEquivalent: "h")
        hideItem.target = self
        appMenu.addItem(hideItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 ChatDeck", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        // Edit Menu (enables Cmd+C/V/A/X in search field!)
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        // Window / Workspace Menu
        let winMenuItem = NSMenuItem()
        mainMenu.addItem(winMenuItem)
        let winMenu = NSMenu(title: "窗口")
        let addAppMenuItem = NSMenuItem(title: "添加更多应用…", action: #selector(openAppPicker), keyEquivalent: "n")
        addAppMenuItem.target = self
        winMenu.addItem(addAppMenuItem)

        let realignMenuItem = NSMenuItem(title: "重新对齐当前窗口", action: #selector(menuRealign), keyEquivalent: "r")
        realignMenuItem.target = self
        winMenu.addItem(realignMenuItem)

        let resetMenuItem = NSMenuItem(title: "居中重置窗口位置", action: #selector(menuResetPosition), keyEquivalent: "0")
        resetMenuItem.target = self
        winMenu.addItem(resetMenuItem)

        winMenu.addItem(.separator())

        let minItem = NSMenuItem(title: "最小化工作台", action: #selector(menuMinimize), keyEquivalent: "m")
        minItem.target = self
        winMenu.addItem(minItem)

        let closeItem = NSMenuItem(title: "关闭当前弹窗", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        winMenu.addItem(closeItem)
        winMenuItem.submenu = winMenu

        NSApp.mainMenu = mainMenu
    }

    // MARK: - Menu Actions

    @objc private func menuToggleWorkspace() {
        WindowOrchestrator.shared.toggleWorkspaceVisibility()
    }

    @objc private func menuHideWorkspace() {
        WindowOrchestrator.shared.hideWorkspace()
    }

    @objc private func menuMinimize() {
        WindowOrchestrator.shared.minimizeWorkspace()
    }

    @objc private func menuRealign() {
        WindowOrchestrator.shared.realignActiveApp()
    }

    @objc private func menuResetPosition() {
        WindowOrchestrator.shared.resetWindowToCenter()
    }

    @objc private func menuSelectApp(_ sender: NSMenuItem) {
        WindowOrchestrator.shared.selectApp(at: sender.tag)
    }

    @objc func checkForUpdates() {
        Self.updater.checkForUpdates(manual: true, openWindow: true)
    }
}
