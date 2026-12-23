import AppKit
import SwiftUI

final class CleanLensAppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var openMainWindowAction: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Ignore `flag` because MenuBarExtra's status-bar window causes macOS to report
        // `hasVisibleWindows == true` even after the main CleanLens window has been closed!
        MainActor.assumeIsolated {
            Self.bringMainWindowToFront()
        }
        return false
    }

    @MainActor
    static func bringMainWindowToFront(fallbackOpen: (() -> Void)? = nil) {
        NSApp.activate(ignoringOtherApps: true)

        // Find an existing live/minimized main window (excluding closed hidden windows, popovers & status bar windows)
        if let existing = NSApp.windows.first(where: { win in
            let typeName = String(describing: type(of: win))
            let isStatusOrPopover = typeName.contains("StatusBar") || typeName.contains("MenuBarExtra") || win is NSPanel
            return !isStatusOrPopover && win.canBecomeMain && (win.isVisible || win.isMiniaturized)
        }) {
            if existing.isMiniaturized {
                existing.deminiaturize(nil)
            }
            existing.makeKeyAndOrderFront(nil)
            existing.orderFrontRegardless()
            return
        }

        // Main window was closed (red × / ⌘W): always reopen cleanly through SwiftUI's official `openWindow(id: "main")`!
        if let open = fallbackOpen ?? openMainWindowAction {
            open()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                NSApp.activate(ignoringOtherApps: true)
                for win in NSApp.windows where win.canBecomeMain && !(win is NSPanel) && win.isVisible {
                    win.makeKeyAndOrderFront(nil)
                }
            }
        }
    }
}

@main
struct CleanLensApp: App {
    @NSApplicationDelegateAdaptor(CleanLensAppDelegate.self) private var appDelegate
    @StateObject private var state = AppState()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("CleanLens", id: "main") {
            MainWindowView()
                .environmentObject(state)
                .frame(minWidth: 880, minHeight: 600)
                .onAppear {
                    let trigger = openWindow
                    CleanLensAppDelegate.openMainWindowAction = {
                        trigger(id: "main")
                    }
                }
        }
        .defaultSize(width: 1120, height: 720)
        .windowStyle(.hiddenTitleBar)

        MenuBarExtra {
            MenuBarPopoverView()
                .environmentObject(state)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: menuBarIconName)
                Text(ByteFmt.compactGB(state.diskStatus.rawFreeBytes))
                    .monospacedDigit()
            }
            .onAppear {
                let trigger = openWindow
                CleanLensAppDelegate.openMainWindowAction = {
                    trigger(id: "main")
                }
            }
        }
        .menuBarExtraStyle(.window)
    }

    private var menuBarIconName: String {
        let gb = Double(state.diskStatus.rawFreeBytes) / 1_000_000_000.0
        if gb < 12 { return "externaldrive.badge.exclamationmark" }
        return "internaldrive"
    }
}
