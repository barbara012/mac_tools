import AppKit
import SwiftUI

@main
@MainActor
final class RimeStudioAppDelegate: NSObject, NSApplicationDelegate {
    static let updater = MacToolsUpdater(appID: "rimestudio", appDisplayName: "RimeStudio")

    private var mainWindowController: MainWindowController?

    static func main() {
        let app = NSApplication.shared
        let delegate = RimeStudioAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()

        let controller = MainWindowController(
            state: RimeStudioState.shared,
            updater: Self.updater,
            squirrelInstaller: SquirrelInstaller.shared
        )
        self.mainWindowController = controller
        controller.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)

        Self.updater.scheduleAutomaticCheck()
        let inst = RimeStudioState.shared.installation
        SquirrelInstaller.shared.scheduleInitialCheck(
            isInstalled: inst.isSquirrelInstalled,
            localVersion: inst.distributionVersion
        )
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        let wasInstalled = RimeStudioState.shared.installation.isSquirrelInstalled
        let isNowInstalled = FileManager.default.fileExists(atPath: RimeStudioState.shared.manager.squirrelAppURL.path)
        if wasInstalled != isNowInstalled {
            RimeStudioState.shared.reloadFromDisk()
        }
        SquirrelInstaller.shared.refreshInputSourceStatus()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            mainWindowController?.showWindow(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu(title: "RimeStudio")
        appMenu.addItem(withTitle: "关于 RimeStudio", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let updateItem = NSMenuItem(title: "检查更新…", action: #selector(checkForUpdates), keyEquivalent: "")
        updateItem.target = self
        appMenu.addItem(updateItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏 RimeStudio", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "退出 RimeStudio", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        // File / Config menu
        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "配置")
        let saveDeploy = NSMenuItem(title: "保存并重新部署鼠须管", action: #selector(saveAndDeploy), keyEquivalent: "s")
        saveDeploy.target = self
        fileMenu.addItem(saveDeploy)
        let deployOnly = NSMenuItem(title: "立即重新部署", action: #selector(deployOnly), keyEquivalent: "r")
        deployOnly.target = self
        fileMenu.addItem(deployOnly)
        let openDir = NSMenuItem(title: "在访达中打开 ~/Library/Rime", action: #selector(openRimeDir), keyEquivalent: "o")
        openDir.target = self
        fileMenu.addItem(openDir)
        fileMenu.addItem(.separator())
        let squirrelMgr = NSMenuItem(title: "安装或更新鼠须管输入法…", action: #selector(openSquirrelManager), keyEquivalent: "")
        squirrelMgr.target = self
        fileMenu.addItem(squirrelMgr)
        fileMenuItem.submenu = fileMenu

        // Edit menu (enables Cmd+C/V/A/X in search and text fields)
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

        // Window menu
        let winMenuItem = NSMenuItem()
        mainMenu.addItem(winMenuItem)
        let winMenu = NSMenu(title: "窗口")
        winMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        winMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        winMenuItem.submenu = winMenu

        NSApp.mainMenu = mainMenu
    }

    @objc private func saveAndDeploy() {
        RimeStudioState.shared.saveAndDeploy()
    }

    @objc private func deployOnly() {
        RimeStudioState.shared.triggerDeployOnly()
    }

    @objc private func openRimeDir() {
        RimeStudioState.shared.openUserRimeFolder()
    }

    @objc private func checkForUpdates() {
        Self.updater.checkForUpdates(manual: true, openWindow: true)
    }

    @objc private func openSquirrelManager() {
        let inst = RimeStudioState.shared.installation
        SquirrelInstaller.shared.openSheetAndCheck(
            isInstalled: inst.isSquirrelInstalled,
            localVersion: inst.distributionVersion
        )
    }
}

@MainActor
final class MainWindowController: NSWindowController {
    init(state: RimeStudioState, updater: MacToolsUpdater, squirrelInstaller: SquirrelInstaller) {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1080, height: 740),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        super.init(window: win)

        win.title = "RimeStudio — 鼠须管配置台"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = false
        win.isReleasedWhenClosed = false
        win.backgroundColor = RimeTheme.canvasNSColor
        win.minSize = NSSize(width: 920, height: 640)
        win.center()

        let root = MainWindowView(state: state, updater: updater, squirrelInstaller: squirrelInstaller)
        win.contentView = NSHostingView(rootView: root)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
