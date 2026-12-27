import AppKit
import Darwin
import IcedAmericanoCore
import SwiftUI

@main
struct IcedAmericanoLauncher {
    static func main() {
        // Ignore SIGPIPE globally so closed Unix sockets never terminate the app.
        signal(SIGPIPE, SIG_IGN)
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var state: AppState!
    private var menuBarController: MenuBarController!
    private var dashboardWindow: NSWindow?
    private var sigIntSource: DispatchSourceSignal?
    private var sigTermSource: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Single-instance guard: avoid tearing down an existing running instance's system proxy.
        let bundleId = Bundle.main.bundleIdentifier ?? "com.icedamericano.mac"
        let myPid = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
            .filter { $0.processIdentifier != myPid }
        if let existing = others.first {
            existing.activate(options: [.activateAllWindows])
            NSApp.terminate(nil)
            return
        }

        let appState = AppState()
        self.state = appState
        appState.applyAppAppearance()

        setupMainMenu()

        self.menuBarController = MenuBarController(
            state: appState,
            onOpenDashboard: { [weak self] in self?.openOrFocusDashboard() },
            onQuit: { [weak self] in self?.cleanQuit() }
        )

        installSignalHandlers()
        openOrFocusDashboard()

        if appState.settings.autoStartCore {
            Task { await appState.startCore() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openOrFocusDashboard()
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.isFileURL {
            state.importProfileFromFile(url)
        }
        openOrFocusDashboard()
    }

    func applicationWillTerminate(_ notification: Notification) {
        state?.synchronousEmergencyShutdown()
    }

    func openOrFocusDashboard() {
        if let win = dashboardWindow {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            state.isDashboardVisible = true
            state.isDashboardFocused = true
            return
        }

        let rootView = MainWindowView(state: state)
        let hosting = NSHostingController(rootView: rootView)
        let win = NSWindow(contentViewController: hosting)
        win.title = "冰美式"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = true
        win.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        win.setContentSize(NSSize(width: 1060, height: 660))
        win.minSize = NSSize(width: 920, height: 600)
        win.isReleasedWhenClosed = false
        win.center()
        win.delegate = self
        win.makeKeyAndOrderFront(nil)

        self.dashboardWindow = win
        state.isDashboardVisible = true
        state.isDashboardFocused = true
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        // Release window & SwiftUI hosting tree when closed -> reclaims ~40-50 MB UI RAM & ensures 0.0% idle CPU!
        state?.isDashboardFocused = false
        state?.isDashboardVisible = false
        dashboardWindow?.delegate = nil
        dashboardWindow = nil
    }

    func windowDidMiniaturize(_ notification: Notification) {
        state?.isDashboardFocused = false
        state?.isDashboardVisible = false
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        state?.isDashboardVisible = true
        state?.isDashboardFocused = dashboardWindow?.isKeyWindow ?? false
    }

    func windowDidBecomeKey(_ notification: Notification) {
        state?.isDashboardFocused = true
    }

    func windowDidResignKey(_ notification: Notification) {
        state?.isDashboardFocused = false
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let win = dashboardWindow else { return }
        let visible = win.occlusionState.contains(.visible) && !win.isMiniaturized
        state?.isDashboardVisible = visible
        if !visible {
            state?.isDashboardFocused = false
        }
    }

    private func cleanQuit() {
        // NSApp.terminate triggers applicationWillTerminate once (idempotent emergency shutdown).
        NSApp.terminate(nil)
    }

    private func installSignalHandlers() {
        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)

        let intSrc = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        intSrc.setEventHandler { [weak self] in
            self?.state?.synchronousEmergencyShutdown()
            Darwin.exit(0)
        }
        intSrc.resume()
        self.sigIntSource = intSrc

        let termSrc = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termSrc.setEventHandler { [weak self] in
            self?.state?.synchronousEmergencyShutdown()
            Darwin.exit(0)
        }
        termSrc.resume()
        self.sigTermSource = termSrc
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App Menu
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "打开主界面", action: #selector(menuOpenDashboard), keyEquivalent: "0")
        appMenu.addItem(withTitle: "检查更新…", action: #selector(menuCheckForUpdates), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "启动 / 停止", action: #selector(menuToggle), keyEquivalent: "t")
        appMenu.addItem(withTitle: "刷新 DNS 缓存", action: #selector(menuFlushDns), keyEquivalent: "r")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏冰美式", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "退出冰美式", action: #selector(menuQuit), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        // Edit Menu (enables Cmd+C/V/X/A in TextFields & Config Editor!)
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

        // Window Menu
        let winItem = NSMenuItem()
        let winMenu = NSMenu(title: "窗口")
        winMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        winMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        winItem.submenu = winMenu
        mainMenu.addItem(winItem)

        NSApp.mainMenu = mainMenu
    }

    @objc private func menuOpenDashboard() { openOrFocusDashboard() }
    @objc private func menuCheckForUpdates() {
        state.updater.checkForUpdates(manual: true, openWindow: true)
    }
    @objc private func menuToggle() { state.toggleStartStop() }
    @objc private func menuFlushDns() { state.flushDnsCache() }
    @objc private func menuQuit() { cleanQuit() }
}
