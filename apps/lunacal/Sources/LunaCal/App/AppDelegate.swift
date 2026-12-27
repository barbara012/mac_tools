import AppKit
import SwiftUI

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    public static let updater = MacToolsUpdater(appID: "lunacal", appDisplayName: "LunaCal")

    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var contextMenu: NSMenu?

    private var observers: [NSObjectProtocol] = []
    private var localKeyMonitor: Any?
    private var idleReleaseTask: Task<Void, Never>?
    private var lastEventRefreshTime: Date = .distantPast

    public func applicationDidFinishLaunching(_ notification: Notification) {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            let bundleId = Bundle.main.bundleIdentifier ?? "com.lunacal.mac"
            let myPid = ProcessInfo.processInfo.processIdentifier
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
                .filter { $0.processIdentifier != myPid }
            if !others.isEmpty {
                NSApp.terminate(nil)
                return
            }
        }

        NSApp.setActivationPolicy(.accessory)

        setupMainMenu()
        setupStatusItem()
        setupPopover()
        setupObservers()
        setupGlobalHotKey()
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            Self.updater.scheduleAutomaticCheck()
        }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if popover?.isShown != true {
            togglePopover()
        }
        return false
    }

    public func applicationWillTerminate(_ notification: Notification) {
        for obs in observers {
            NotificationCenter.default.removeObserver(obs)
        }
        observers.removeAll()
        removeKeyMonitor()
    }

    // MARK: - Status Bar

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.statusItem = item

        let menu = NSMenu()
        let prefItem = NSMenuItem(title: "偏好设置…", action: #selector(openPreferences), keyEquivalent: ",")
        prefItem.target = self
        menu.addItem(prefItem)
        let updateItem = NSMenuItem(title: "检查更新…", action: #selector(checkForUpdates), keyEquivalent: "")
        updateItem.target = self
        menu.addItem(updateItem)
        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "退出 LunaCal", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        self.contextMenu = menu

        if let button = item.button {
            button.target = self
            button.action = #selector(statusBarClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "LunaCal"
        }

        updateStatusBarDisplay()
    }

    public func updateStatusBarDisplay() {
        guard let button = statusItem?.button else { return }
        let settings = AppSettings.shared
        let now = Date()
        let day = Calendar.autoupdatingCurrent.component(.day, from: now)

        if settings.showIcon {
            button.image = MenuBarIconRenderer.shared.icon(for: settings.iconType, day: day)
            button.imagePosition = settings.showDate ? .imageLeading : .imageOnly
        } else {
            button.image = nil
            button.imagePosition = .noImage
        }

        if settings.showDate {
            let formatted = settings.dateType.format(now)
            button.title = settings.showIcon ? " \(formatted)" : formatted
        } else {
            button.title = settings.showIcon ? "" : "LunaCal"
        }
    }

    // MARK: - Popover & Smart Lifecycle

    private func setupPopover() {
        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.delegate = self
        self.popover = pop
    }

    private func ensureContentController() {
        guard let popover else { return }
        if popover.contentViewController == nil {
            let host = NSHostingController(rootView: CalendarPanelView())
            host.sizingOptions = [.preferredContentSize]
            popover.contentViewController = host
        }
        popover.appearance = AppSettings.shared.theme.nsAppearance
    }

    @objc private func statusBarClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover()
            return
        }
        if event.type == .rightMouseUp || (event.type == .leftMouseUp && event.modifierFlags.contains(.control)) {
            if let menu = contextMenu, let statusItem {
                statusItem.menu = menu
                statusItem.button?.performClick(nil)
                statusItem.menu = nil
            }
        } else {
            togglePopover()
        }
    }

    @objc public func togglePopover() {
        guard let popover, let button = statusItem?.button else { return }

        if popover.isShown {
            // Closing NEVER resets selectedDate or triggers EventKit fetches!
            popover.performClose(nil)
            return
        }

        idleReleaseTask?.cancel()
        idleReleaseTask = nil

        // Only snap to today if the day actually rolled over
        CalendarState.shared.refreshTodayIfNeeded()
        ensureContentController()

        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        installKeyMonitor()

        // Async background refresh only if stale (> 60s since last sync)
        let now = Date()
        if now.timeIntervalSince(lastEventRefreshTime) > 60 {
            lastEventRefreshTime = now
            EventKitStore.shared.ensureMonthLoaded(
                CalendarState.shared.displayedMonth,
                range: CalendarState.shared.gridRange,
                forceRefresh: true
            )
        }
    }

    public func popoverDidClose(_ notification: Notification) {
        removeKeyMonitor()
        guard AppSettings.shared.releaseViewWhenClosed else { return }

        // Release SwiftUI hosting tree after 15s idle so background memory stays tiny
        idleReleaseTask?.cancel()
        idleReleaseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard !Task.isCancelled, let self, let popover = self.popover, !popover.isShown else { return }
            popover.contentViewController = nil
        }
    }

    // MARK: - Keyboard Navigation (Active ONLY While Popover Is Open)

    private func installKeyMonitor() {
        removeKeyMonitor()
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let popover = self.popover, popover.isShown else { return event }
            // Do not hijack typing inside sheets/text fields
            if let responder = popover.contentViewController?.view.window?.firstResponder,
               responder is NSTextView {
                return event
            }

            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            switch event.keyCode {
            case 53: // Esc
                popover.performClose(nil)
                return nil
            case 123: // Left
                if flags.contains(.command) {
                    CalendarState.shared.moveMonth(by: -1)
                } else {
                    CalendarState.shared.moveSelectedDay(by: -1)
                }
                return nil
            case 124: // Right
                if flags.contains(.command) {
                    CalendarState.shared.moveMonth(by: 1)
                } else {
                    CalendarState.shared.moveSelectedDay(by: 1)
                }
                return nil
            case 126: // Up
                CalendarState.shared.moveSelectedDay(by: -7)
                return nil
            case 125: // Down
                CalendarState.shared.moveSelectedDay(by: 7)
                return nil
            case 49: // Space -> Today
                CalendarState.shared.jumpToToday()
                return nil
            default:
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
    }

    // MARK: - Observers & HotKey

    private func setupObservers() {
        let nc = NotificationCenter.default

        observers.append(nc.addObserver(forName: .lunaMenuBarConfigChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.updateStatusBarDisplay()
                self?.popover?.appearance = AppSettings.shared.theme.nsAppearance
            }
        })

        observers.append(nc.addObserver(forName: .lunaPinPopoverChanged, object: nil, queue: .main) { [weak self] note in
            let pinned = (note.object as? Bool) ?? false
            Task { @MainActor in
                self?.popover?.behavior = pinned ? .applicationDefined : .transient
            }
        })

        observers.append(nc.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.updateStatusBarDisplay()
                CalendarState.shared.refreshTodayIfNeeded()
            }
        })

        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.updateStatusBarDisplay()
                CalendarState.shared.refreshTodayIfNeeded()
            }
        })
    }

    private func setupGlobalHotKey() {
        GlobalHotKeyManager.shared.onTrigger = { [weak self] in
            self?.togglePopover()
        }
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        let prefItem = NSMenuItem(title: "偏好设置…", action: #selector(openPreferences), keyEquivalent: ",")
        prefItem.target = self
        appMenu.addItem(prefItem)
        let updateItem = NSMenuItem(title: "检查更新…", action: #selector(checkForUpdates), keyEquivalent: "")
        updateItem.target = self
        appMenu.addItem(updateItem)
        appMenu.addItem(.separator())
        let quitItem = NSMenuItem(title: "退出 LunaCal", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)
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

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        NSApp.mainMenu = mainMenu
    }

    @objc private func openPreferences() {
        SettingsWindowController.shared.show()
    }

    @objc private func checkForUpdates() {
        popover?.performClose(nil)
        Self.updater.checkForUpdates(manual: true, openWindow: true)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
