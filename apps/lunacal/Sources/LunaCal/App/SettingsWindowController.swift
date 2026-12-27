import AppKit
import SwiftUI

@MainActor
public final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    public static let shared = SettingsWindowController()

    private let tabViewController = NSTabViewController()
    private var themeObserver: NSObjectProtocol?

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 452, height: 340),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "LunaCal 偏好设置"
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        window.delegate = self

        tabViewController.tabStyle = .toolbar
        tabViewController.addTabViewItem(makeTab(title: "通用", symbol: "gearshape", view: GeneralSettingsView()))
        tabViewController.addTabViewItem(makeTab(title: "外观", symbol: "paintbrush", view: AppearanceSettingsView()))
        tabViewController.addTabViewItem(makeTab(title: "日历", symbol: "calendar", view: CalendarSettingsView()))
        tabViewController.addTabViewItem(makeTab(title: "关于", symbol: "info.circle", view: AboutSettingsView()))

        window.contentViewController = tabViewController
        applyThemeAppearance()

        themeObserver = NotificationCenter.default.addObserver(
            forName: .lunaMenuBarConfigChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.applyThemeAppearance()
            }
        }
    }

    private func applyThemeAppearance() {
        window?.appearance = AppSettings.shared.theme.nsAppearance
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func makeTab<V: View>(title: String, symbol: String, view: V) -> NSTabViewItem {
        let host = NSHostingController(rootView: view)
        let item = NSTabViewItem(viewController: host)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        return item
    }

    public func show() {
        applyThemeAppearance()
        window?.center()
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
