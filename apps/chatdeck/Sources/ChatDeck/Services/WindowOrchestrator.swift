import AppKit
import ApplicationServices
import Combine
import Foundation
import QuartzCore

/// Serializes and coalesces background AX position updates when dragging the sidebar so
/// slow Electron/Qt targets never block the sidebar's main thread or accumulate lag backlogs.
private final class AXFramePusher: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.chatdeck.axFramePusher", qos: .userInteractive)
    private let lock = NSLock()
    private var pending: (window: AXUIElement, axOrigin: CGPoint, size: CGSize?)?
    private var isScheduled = false

    func push(window: AXUIElement, axOrigin: CGPoint, size: CGSize? = nil) {
        lock.lock()
        pending = (window, axOrigin, size)
        let shouldSchedule = !isScheduled
        if shouldSchedule { isScheduled = true }
        lock.unlock()

        if shouldSchedule {
            queue.async { [weak self] in
                self?.drain()
            }
        }
    }

    private func drain() {
        while true {
            lock.lock()
            guard let work = pending else {
                isScheduled = false
                lock.unlock()
                return
            }
            pending = nil
            lock.unlock()

            _ = AccessibilityHelper.setWindowPosition(work.window, axPoint: work.axOrigin)
            if let sz = work.size {
                _ = AccessibilityHelper.setWindowSize(work.window, size: sz)
            }
        }
    }
}

/// Thread-safe generation gate so background hidden-app pre-sync aborts instantly on any new switch or drag.
private final class AtomicGeneration: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int = 0

    @discardableResult
    func bump() -> Int {
        lock.lock()
        value &+= 1
        let v = value
        lock.unlock()
        return v
    }

    var current: Int {
        lock.lock()
        let v = value
        lock.unlock()
        return v
    }
}

enum StageState: Equatable {
    case hidden
    case needsAccessibility
    case noAppsConfigured
    case notInstalled(ManagedApp)
    case notRunning(ManagedApp)
    case launching(ManagedApp)
    case noWindow(ManagedApp)
    case detached(ManagedApp)
}

/// Core window orchestration engine for ChatDeck.
/// Coordinates sidebar geometry, target app AX snapping, bidirectional move/resize sync,
/// Z-order pairing, and automatic activation tracking.
@MainActor
final class WindowOrchestrator: NSObject, ObservableObject {
    static let shared = WindowOrchestrator()

    // MARK: - Published UI State

    @Published private(set) var selectedAppID: UUID?
    @Published private(set) var runningBundleIDs: Set<String> = []
    @Published private(set) var hasAccessibilityPermission: Bool = AccessibilityHelper.isTrusted
    @Published private(set) var stageState: StageState = .hidden
    @Published private(set) var isMaximized: Bool = false
    @Published private(set) var isWorkspaceHidden: Bool = false

    /// Set to true while Settings or Add App sheet/window is open so focus stays in ChatDeck.
    var isAuxiliaryWindowOpen: Bool = false

    // MARK: - Window Controllers (wired by AppDelegate)

    weak var sidebarController: SidebarWindowController?
    weak var stageController: StageWindowController?

    // MARK: - Geometry State (AppKit bottom-left screen coordinates)

    private(set) var workspaceFrame: CGRect = .zero
    private var preMaximizeFrame: CGRect?

    var sidebarWidth: CGFloat {
        CGFloat(SettingsStore.shared.settings.sidebarWidth)
    }

    var sidebarFrame: CGRect {
        CGRect(
            x: workspaceFrame.origin.x,
            y: workspaceFrame.origin.y,
            width: sidebarWidth,
            height: workspaceFrame.size.height
        )
    }

    var contentFrame: CGRect {
        CGRect(
            x: workspaceFrame.origin.x + sidebarWidth,
            y: workspaceFrame.origin.y,
            width: max(AppSettings.minimumContentWidth, workspaceFrame.size.width - sidebarWidth),
            height: max(AppSettings.minimumHeight, workspaceFrame.size.height)
        )
    }

    var selectedApp: ManagedApp? {
        guard let id = selectedAppID else { return nil }
        return SettingsStore.shared.apps.first(where: { $0.id == id })
    }

    // MARK: - Sync & Tracking State

    private var isProgrammaticWindowUpdate = false
    private var shellDrivingUntil: Date = .distantPast
    private var suppressExternalActivationUntil: Date = .distantPast
    private var saveFrameWorkItem: DispatchWorkItem?
    private var pendingHideWorkItem: DispatchWorkItem?
    private var launchPollTask: Task<Void, Never>?

    /// Cached main window AXUIElement per PID to avoid hijacking image previews / Mini Programs / popups.
    private var cachedMainWindows: [pid_t: AXElementBox] = [:]

    /// Active AXObserver watching the currently selected chat app.
    private var axObserver: AXObserver?
    private var observedPID: pid_t?
    private var observedWindow: AXUIElement?
    private var observedWindowID: CGWindowID?
    private var observedWindowResizable: Bool = true

    /// High-frequency (250Hz) live drag/resize tracking powered by WindowServer CGWindowBounds + predictive titlebar lock.
    private var liveDragTimer: DispatchSourceTimer?
    private var isLiveDragActive = false
    private var isDraggingOwnWindow = false
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var mouseEventTap: CFMachPort?
    private var mouseEventTapSource: CFRunLoopSource?
    private var didMoveDuringLiveDrag = false
    private var didHideOthersForCurrentMove = false
    private var dragStartMouse: CGPoint = .zero
    private var dragStartAppFrame: CGRect = .zero
    private var lockedGrabOffset: CGPoint?
    private let axPusher = AXFramePusher()
    private let preSyncQueue = DispatchQueue(label: "com.chatdeck.preSyncHidden", qos: .utility)
    private let preSyncGen = AtomicGeneration()
    private var selectionEpoch: Int = 0
    private var inFlightUnhides: Set<String> = []
    private var cancelledUnhides: [String: Date] = [:]
    private var lastAppliedSettingsSnapshot: AppSettings = SettingsStore.shared.settings

    /// Hardware VSYNC displayLink (120Hz Retina / 144Hz external) running 10µs CGSGetWindowBounds
    /// so sidebar stays glued to the active chat window even if macOS restricts global mouse taps.
    private var vsyncDisplayLink: CADisplayLink?
    private var lastExternalMoveTime: CFTimeInterval = 0
    private var needsPersistAfterExternalMove = false

    private var permissionTimer: Timer?
    private var trackingTimer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var cancellables: Set<AnyCancellable> = []

    private override init() {
        super.init()
        restoreInitialWorkspaceFrame()
    }

    // MARK: - Lifecycle

    func start() {
        hasAccessibilityPermission = AccessibilityHelper.isTrusted
        refreshRunningApps()
        observeWorkspaceNotifications()
        observeSettingsChanges()
        installMouseTrackingMonitors()
        startPermissionWatcher()
        startIdleWatchdog()
        installVSyncDisplayLink()

        DockBadgeMonitor.shared.start()
        HotkeyManager.shared.onToggleWorkspace = { [weak self] in
            self?.toggleWorkspaceVisibility()
        }
        HotkeyManager.shared.onSelectAppAtIndex = { [weak self] index in
            self?.selectApp(at: index)
        }
        HotkeyManager.shared.start()

        // Position windows before showing
        applyFramesToOwnWindows()
        sidebarController?.showWindow(nil)

        // Pick initial app: last selected, or first running managed app, or first preset
        let apps = SettingsStore.shared.apps
        let initialApp: ManagedApp? = {
            if let lastBundle = SettingsStore.shared.settings.lastSelectedBundleID,
               let matched = apps.first(where: { $0.bundleIdentifier == lastBundle }) {
                return matched
            }
            if let running = apps.first(where: { runningBundleIDs.contains($0.bundleIdentifier) }) {
                return running
            }
            return apps.first
        }()

        if !hasAccessibilityPermission {
            selectedAppID = initialApp?.id
            updateStageState(.needsAccessibility)
            AccessibilityHelper.requestPermissionPrompt()
        } else if let app = initialApp {
            selectApp(app, allowAutoLaunch: false)
        } else {
            updateStageState(.noAppsConfigured)
        }
    }

    func stop() {
        permissionTimer?.invalidate()
        trackingTimer?.invalidate()
        removeVSyncDisplayLink()
        stopLiveDragTracking()
        removeMouseTrackingMonitors()
        launchPollTask?.cancel()
        detachAXObserver()
        DockBadgeMonitor.shared.stop()
        HotkeyManager.shared.stop()

        let nc = NSWorkspace.shared.notificationCenter
        for token in workspaceObservers {
            nc.removeObserver(token)
        }
        workspaceObservers.removeAll()
    }

    /// Ensures the currently selected app is left visible when quitting ChatDeck so no chat app is stranded hidden.
    func prepareForTermination() {
        stop()
        if let app = selectedApp?.runningApplication(), app.isHidden {
            app.unhide()
        }
    }

    // MARK: - Initial Frame & Persistence

    private func restoreInitialWorkspaceFrame() {
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? CGRect(x: 100, y: 100, width: 1440, height: 900)

        if let saved = SettingsStore.shared.settings.savedWorkspaceFrame?.cgRect,
           saved.width >= sidebarWidth + AppSettings.minimumContentWidth,
           saved.height >= AppSettings.minimumHeight,
           NSScreen.screens.contains(where: { $0.visibleFrame.intersects(saved) }) {
            workspaceFrame = saved
        } else {
            let w = min(AppSettings.defaultWorkspaceSize.width, visible.width - 80)
            let h = min(AppSettings.defaultWorkspaceSize.height, visible.height - 80)
            let x = visible.midX - w / 2
            let y = visible.midY - h / 2
            workspaceFrame = CGRect(x: round(x), y: round(y), width: round(w), height: round(h))
        }
    }

    private func scheduleSaveWorkspaceFrame() {
        saveFrameWorkItem?.cancel()
        let frameToSave = workspaceFrame
        let targetContent = contentFrame
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            SettingsStore.shared.settings.savedWorkspaceFrame = CodableRect(frameToSave)
            self.didHideOthersForCurrentMove = false
            self.preSyncHiddenManagedApps(to: targetContent)
        }
        saveFrameWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: item)
    }

    /// Silently moves currently hidden managed apps that expose their AX window while hidden
    /// (e.g. Telegram, QQ, WeCom, Doubao, Mail) to `targetContent` on a serial queue.
    /// Automatically skips apps that withdraw AX windows when hidden (e.g. Qt WeChat 4.x) and aborts
    /// immediately if the user starts switching tabs or dragging again.
    private func preSyncHiddenManagedApps(to targetContent: CGRect) {
        guard hasAccessibilityPermission else { return }
        let activeBundle = selectedApp?.bundleIdentifier
        var targets: [(running: NSRunningApplication, cached: AXElementBox?)] = []

        for app in SettingsStore.shared.apps {
            guard app.bundleIdentifier != activeBundle, !app.isDetached else { continue }
            // Skip Qt WeChat 4.x while hidden — poking hidden Qt windows via AX can wake/pop them out!
            if app.bundleIdentifier == "com.tencent.xinWeChat" { continue }
            guard let running = app.runningApplication(), running.isHidden else { continue }
            targets.append((running, cachedMainWindows[running.processIdentifier]))
        }
        guard !targets.isEmpty else { return }

        let gen = preSyncGen.bump()
        let gate = preSyncGen
        preSyncQueue.async {
            for entry in targets {
                guard gate.current == gen else { return }
                guard entry.running.isHidden, !entry.running.isTerminated else { continue }
                let pid = entry.running.processIdentifier
                // Require live AXWindows exposure while hidden — never poke withdrawn/stale handles
                guard let win = AccessibilityHelper.findMainWindow(
                    for: entry.running,
                    cachedWindow: entry.cached?.element,
                    preferredFrame: targetContent
                ) else {
                    continue
                }
                guard AccessibilityHelper.isWindowResizable(win) else { continue }

                let wid = AccessibilityHelper.cgWindowID(for: win, pid: pid)
                let cur = wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                    ?? AccessibilityHelper.windowCocoaFrame(win)
                if let cur, Self.frameDelta(cur, targetContent) <= 1.5 {
                    continue
                }

                guard gate.current == gen, entry.running.isHidden else { return }
                AccessibilityHelper.setWindowCocoaFrame(win, cocoaRect: targetContent, setSize: true)

                // Cross-monitor moves (e.g. 2x Retina -> 1x external) occasionally need a second pass to finalize size
                usleep(25_000)
                guard gate.current == gen else { return }
                if entry.running.isHidden, !entry.running.isTerminated {
                    let after = wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                        ?? AccessibilityHelper.windowCocoaFrame(win)
                    if let after, Self.frameDelta(after, targetContent) > 2.0 {
                        AccessibilityHelper.setWindowCocoaFrame(win, cocoaRect: targetContent, setSize: true)
                    }
                }
            }
        }
    }

    private nonisolated static func frameDelta(_ a: CGRect, _ b: CGRect) -> CGFloat {
        abs(a.origin.x - b.origin.x)
            + abs(a.origin.y - b.origin.y)
            + abs(a.width - b.width)
            + abs(a.height - b.height)
    }

    func resetWindowToCenter() {
        isMaximized = false
        preMaximizeFrame = nil
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? CGRect(x: 100, y: 100, width: 1440, height: 900)
        let w = min(AppSettings.defaultWorkspaceSize.width, visible.width - 80)
        let h = min(AppSettings.defaultWorkspaceSize.height, visible.height - 80)
        workspaceFrame = CGRect(
            x: round(visible.midX - w / 2),
            y: round(visible.midY - h / 2),
            width: round(w),
            height: round(h)
        )
        shellDrivingUntil = Date().addingTimeInterval(0.35)
        applyFramesToOwnWindows()
        snapActiveAppToContentFrame(raise: true)
        scheduleSaveWorkspaceFrame()
        if isWorkspaceHidden {
            showWorkspace()
        }
    }

    // MARK: - App Selection & Switching

    func selectApp(at index: Int) {
        let apps = SettingsStore.shared.apps
        guard index >= 0, index < apps.count else { return }
        selectApp(apps[index], allowAutoLaunch: SettingsStore.shared.settings.autoLaunchOnSelect)
    }

    func selectApp(_ app: ManagedApp, allowAutoLaunch: Bool? = nil) {
        let shouldAutoLaunch = allowAutoLaunch ?? SettingsStore.shared.settings.autoLaunchOnSelect
        let previousApp = selectedApp

        // Cancel any background pre-sync and invalidate all in-flight tasks from previous switches
        selectionEpoch &+= 1
        preSyncGen.bump()
        launchPollTask?.cancel()
        launchPollTask = nil
        pendingHideWorkItem?.cancel()

        // If the user switched away from an app whose async `unhide()` was still in flight (e.g. Qt WeChat 4.x),
        // immediately cancel & guard against its delayed pop-out!
        if let prev = previousApp, prev.id != app.id, inFlightUnhides.remove(prev.bundleIdentifier) != nil {
            cancelledUnhides[prev.bundleIdentifier] = Date().addingTimeInterval(2.0)
            if let prevRunning = prev.runningApplication() {
                DispatchQueue.global(qos: .utility).async {
                    prevRunning.hide()
                }
                let prevBundle = prev.bundleIdentifier
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    guard let self, self.selectedApp?.bundleIdentifier != prevBundle else { return }
                    if let r = prev.runningApplication(), !r.isHidden {
                        DispatchQueue.global(qos: .utility).async { r.hide() }
                    }
                }
            }
        }
        cancelledUnhides.removeValue(forKey: app.bundleIdentifier)

        selectedAppID = app.id
        SettingsStore.shared.settings.lastSelectedBundleID = app.bundleIdentifier

        if isWorkspaceHidden {
            isWorkspaceHidden = false
            sidebarController?.showWindow(nil)
        }

        guard hasAccessibilityPermission else {
            updateStageState(.needsAccessibility)
            return
        }

        if app.isDetached {
            detachAXObserver()
            updateStageState(.detached(app))
            if let running = app.runningApplication() {
                running.unhide()
                running.activate(options: [])
            }
            return
        }

        guard app.isInstalled else {
            detachAXObserver()
            updateStageState(.notInstalled(app))
            hideOtherManagedApps(except: app.bundleIdentifier)
            return
        }

        guard let running = app.runningApplication() else {
            detachAXObserver()
            if shouldAutoLaunch {
                launchAndAttach(app, previousApp: previousApp)
            } else {
                updateStageState(.notRunning(app))
                hideOtherManagedApps(except: app.bundleIdentifier)
            }
            return
        }

        // App is already running!
        attachAndFocusRunningApp(app, running: running, previousApp: previousApp)
    }

    /// Explicitly launches the currently selected (or given) app from the Stage UI button.
    func launchApp(_ app: ManagedApp) {
        launchAndAttach(app, previousApp: selectedApp)
    }

    /// Re-opens the main window of an already running app whose window was closed with Cmd+W.
    func reopenAppWindow(_ app: ManagedApp) {
        guard let url = app.resolveAppURL() else {
            if let running = app.runningApplication() {
                running.unhide()
                running.activate(options: [])
            }
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        updateStageState(.launching(app))

        NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] running, _ in
            Task { @MainActor in
                guard let self, self.selectedAppID == app.id else { return }
                self.waitForMainWindowAndAttach(app: app, runningApp: running ?? app.runningApplication(), previousApp: nil)
            }
        }
    }

    private func launchAndAttach(_ app: ManagedApp, previousApp: ManagedApp?) {
        guard let url = app.resolveAppURL() else {
            updateStageState(.notInstalled(app))
            return
        }
        updateStageState(.launching(app))
        hideOtherManagedApps(except: app.bundleIdentifier)

        let config = NSWorkspace.OpenConfiguration()
        config.activates = true

        NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] running, error in
            Task { @MainActor in
                guard let self, self.selectedAppID == app.id else { return }
                if error != nil {
                    self.updateStageState(.notRunning(app))
                    return
                }
                self.refreshRunningApps()
                self.waitForMainWindowAndAttach(app: app, runningApp: running ?? app.runningApplication(), previousApp: previousApp)
            }
        }
    }

    private func waitForMainWindowAndAttach(app: ManagedApp, runningApp: NSRunningApplication?, previousApp: ManagedApp?) {
        launchPollTask?.cancel()
        launchPollTask = Task { [weak self] in
            // Poll for up to 12 seconds (48 * 250ms) until the app creates its main window
            for _ in 0..<48 {
                if Task.isCancelled { return }
                guard let self, self.selectedAppID == app.id else { return }

                if let running = runningApp ?? app.runningApplication(), !running.isTerminated {
                    let cached = self.cachedMainWindows[running.processIdentifier]?.element
                    if AccessibilityHelper.findMainWindow(for: running, cachedWindow: cached, preferredFrame: self.contentFrame) != nil {
                        self.attachAndFocusRunningApp(app, running: running, previousApp: previousApp)
                        return
                    }
                }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            if let self, self.selectedAppID == app.id {
                if app.runningApplication() != nil {
                    self.updateStageState(.noWindow(app))
                } else {
                    self.updateStageState(.notRunning(app))
                }
            }
        }
    }

    private func attachAndFocusRunningApp(_ app: ManagedApp, running: NSRunningApplication, previousApp: ManagedApp?) {
        let epoch = selectionEpoch
        suppressExternalActivationUntil = Date().addingTimeInterval(0.60)
        shellDrivingUntil = Date().addingTimeInterval(0.30)

        let wasHidden = running.isHidden
        let pid = running.processIdentifier
        let cached = cachedMainWindows[pid]?.element

        if wasHidden {
            // ZERO-FLASH HIDDEN SWITCH:
            // Only pre-move while hidden if the app exposes its window in live AXWindows while hidden
            // (never poke withdrawn Qt WeChat handles while hidden!).
            let isWeChat = (app.bundleIdentifier == "com.tencent.xinWeChat")
            let hiddenWin = isWeChat ? nil : AccessibilityHelper.findMainWindow(for: running, cachedWindow: cached, preferredFrame: contentFrame)

            if let hiddenWin {
                cachedMainWindows[pid] = AXElementBox(hiddenWin)
                let wid = AccessibilityHelper.cgWindowID(for: hiddenWin, pid: pid)
                let cur = wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                    ?? AccessibilityHelper.windowCocoaFrame(hiddenWin)
                let alreadyAligned = cur.map { Self.frameDelta($0, contentFrame) <= 2.0 } ?? false

                if alreadyAligned {
                    inFlightUnhides.insert(app.bundleIdentifier)
                    running.unhide()
                    completeAttach(app: app, running: running, mainWin: hiddenWin, alreadyVerifiedAligned: true, reconcileAfterUnhide: true, epoch: epoch)
                    return
                }

                // Move while STILL hidden, wait briefly for WindowServer to commit, THEN unhide & raise!
                applyContentFrame(to: hiddenWin)
                launchPollTask?.cancel()
                launchPollTask = Task { [weak self] in
                    guard let self else { return }
                    var movedWhileHidden = false
                    for _ in 0..<8 {
                        try? await Task.sleep(nanoseconds: 8_000_000)
                        if Task.isCancelled || self.selectionEpoch != epoch { return }
                        let nowFr = wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                            ?? AccessibilityHelper.windowCocoaFrame(hiddenWin)
                        if let nowFr, Self.frameDelta(nowFr, self.contentFrame) <= 2.5 {
                            movedWhileHidden = true
                            break
                        }
                    }

                    guard !Task.isCancelled, self.selectionEpoch == epoch else { return }
                    self.inFlightUnhides.insert(app.bundleIdentifier)
                    running.unhide()

                    if movedWhileHidden {
                        self.launchPollTask = nil
                        self.completeAttach(app: app, running: running, mainWin: hiddenWin, alreadyVerifiedAligned: true, reconcileAfterUnhide: true, epoch: epoch)
                        return
                    }

                    await self.snapAndActivateAfterUnhide(app: app, running: running, previousApp: previousApp, epoch: epoch)
                }
                return
            }

            // App withdraws AX windows while hidden (e.g. Qt WeChat 4.x): unhide silently WITHOUT activating yet,
            // snap to contentFrame first, then activate & raise!
            inFlightUnhides.insert(app.bundleIdentifier)
            running.unhide()
            launchPollTask?.cancel()
            launchPollTask = Task { [weak self] in
                await self?.snapAndActivateAfterUnhide(app: app, running: running, previousApp: previousApp, epoch: epoch)
            }
            return
        }

        if let mainWin = AccessibilityHelper.findMainWindow(for: running, cachedWindow: cached, preferredFrame: contentFrame) {
            completeAttach(app: app, running: running, mainWin: mainWin, alreadyVerifiedAligned: false, epoch: epoch)
            return
        }

        reopenOrShowNoWindow(app: app, running: running, previousApp: previousApp, epoch: epoch)
    }

    private func snapAndActivateAfterUnhide(app: ManagedApp, running: NSRunningApplication, previousApp: ManagedApp?, epoch: Int) async {
        let pid = running.processIdentifier
        for _ in 0..<60 {
            if Task.isCancelled || selectionEpoch != epoch { return }
            let c = cachedMainWindows[pid]?.element
            if let found = AccessibilityHelper.findMainWindow(for: running, cachedWindow: c, preferredFrame: contentFrame) {
                cachedMainWindows[pid] = AXElementBox(found)
                let wid = AccessibilityHelper.cgWindowID(for: found, pid: pid)

                // Snap BEFORE activating so it moves behind the current window rather than flashing in front!
                if AccessibilityHelper.isWindowResizable(found) {
                    applyContentFrame(to: found)
                    for _ in 0..<6 {
                        try? await Task.sleep(nanoseconds: 8_000_000)
                        if Task.isCancelled || selectionEpoch != epoch { return }
                        let nowFr = wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                            ?? AccessibilityHelper.windowCocoaFrame(found)
                        if let nowFr, Self.frameDelta(nowFr, contentFrame) <= 2.5 {
                            break
                        }
                        applyContentFrame(to: found)
                    }
                }

                guard !Task.isCancelled, selectionEpoch == epoch else { return }
                launchPollTask = nil
                completeAttach(app: app, running: running, mainWin: found, alreadyVerifiedAligned: true, epoch: epoch)
                return
            }
            try? await Task.sleep(nanoseconds: 12_000_000)
        }
        if !Task.isCancelled && selectionEpoch == epoch {
            launchPollTask = nil
            reopenOrShowNoWindow(app: app, running: running, previousApp: previousApp, epoch: epoch)
        }
    }

    private func reopenOrShowNoWindow(app: ManagedApp, running: NSRunningApplication, previousApp: ManagedApp?, epoch: Int) {
        if let url = app.resolveAppURL() {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            updateStageState(.launching(app))
            NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] reopened, _ in
                Task { @MainActor in
                    guard let self else { return }
                    if self.selectionEpoch != epoch {
                        // User already switched away while openApplication was launching/reopening — restore their chosen app!
                        if let current = self.selectedApp, let curRun = current.runningApplication() {
                            curRun.activate(options: [])
                            if let curWin = self.observedWindow {
                                AccessibilityHelper.raiseWindow(curWin)
                            }
                            self.sidebarController?.orderBesideActiveApp()
                        }
                        return
                    }
                    self.waitForMainWindowAndAttach(app: app, runningApp: reopened ?? running, previousApp: previousApp)
                }
            }
        } else {
            updateStageState(.noWindow(app))
            hideOtherManagedApps(except: app.bundleIdentifier)
        }
    }

    private func completeAttach(app: ManagedApp, running: NSRunningApplication, mainWin: AXUIElement, alreadyVerifiedAligned: Bool, reconcileAfterUnhide: Bool = false, epoch: Int) {
        guard selectionEpoch == epoch else { return }
        let pid = running.processIdentifier
        cachedMainWindows[pid] = AXElementBox(mainWin)

        if AccessibilityHelper.isWindowMinimized(mainWin) {
            AccessibilityHelper.unminimizeWindow(mainWin)
        }

        let wid = AccessibilityHelper.cgWindowID(for: mainWin, pid: pid)
        let needsSnap: Bool
        if alreadyVerifiedAligned {
            needsSnap = false
        } else {
            let currentFrame = wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                ?? AccessibilityHelper.windowCocoaFrame(mainWin)
            needsSnap = currentFrame.map { Self.frameDelta($0, contentFrame) > 1.5 } ?? true
        }

        if needsSnap {
            // Snap BEHIND current front window first, wait briefly for WindowServer commit, THEN raise!
            applyContentFrame(to: mainWin)
            launchPollTask?.cancel()
            launchPollTask = Task { [weak self] in
                guard let self else { return }
                for _ in 0..<6 {
                    try? await Task.sleep(nanoseconds: 8_000_000)
                    if Task.isCancelled || self.selectionEpoch != epoch { return }
                    let nowFr = wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                        ?? AccessibilityHelper.windowCocoaFrame(mainWin)
                    if let nowFr, Self.frameDelta(nowFr, self.contentFrame) <= 2.5 {
                        break
                    }
                }
                guard !Task.isCancelled, self.selectionEpoch == epoch else { return }
                self.launchPollTask = nil
                self.finalizeAttachFocus(app: app, running: running, mainWin: mainWin, reconcile: true, epoch: epoch)
            }
            return
        }

        finalizeAttachFocus(app: app, running: running, mainWin: mainWin, reconcile: reconcileAfterUnhide, epoch: epoch)
    }

    private func finalizeAttachFocus(app: ManagedApp, running: NSRunningApplication, mainWin: AXUIElement, reconcile: Bool, epoch: Int) {
        guard selectionEpoch == epoch else { return }
        inFlightUnhides.remove(app.bundleIdentifier)
        cancelledUnhides.removeValue(forKey: app.bundleIdentifier)

        let pid = running.processIdentifier
        running.activate(options: [])
        AccessibilityHelper.raiseWindow(mainWin)

        if stageState != .hidden {
            updateStageState(.hidden)
        }
        sidebarController?.orderBesideActiveApp()

        attachAXObserver(for: pid, window: mainWin)
        vsyncDisplayLink?.isPaused = false

        if reconcile {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { [weak self] in
                guard let self, self.selectionEpoch == epoch else { return }
                self.reconcileAfterSnap(window: mainWin)
            }
        }
    }

    private func applyContentFrame(to window: AXUIElement) {
        let resizable = AccessibilityHelper.isWindowResizable(window)
        if resizable {
            AccessibilityHelper.setWindowCocoaFrame(window, cocoaRect: contentFrame, setSize: true)
        } else if let currentSize = AccessibilityHelper.windowSize(window) {
            // Non-resizable dialog (e.g., QR code login): center inside contentFrame without altering workspaceFrame
            let centered = CGRect(
                x: round(contentFrame.midX - currentSize.width / 2),
                y: round(contentFrame.midY - currentSize.height / 2),
                width: currentSize.width,
                height: currentSize.height
            )
            AccessibilityHelper.setWindowCocoaFrame(window, cocoaRect: centered, setSize: false)
        }
    }

    private func reconcileAfterSnap(window: AXUIElement) {
        guard AccessibilityHelper.isWindowResizable(window),
              let actual = AccessibilityHelper.windowCocoaFrame(window) else { return }

        // If the app clamped its minimum width or height larger than contentFrame,
        // expand workspaceFrame so sidebar height aligns pixel-perfectly with the app!
        let heightDiff = abs(actual.height - contentFrame.height)
        let widthDiff = abs(actual.width - contentFrame.width)
        let originDiff = abs(actual.origin.x - contentFrame.origin.x) + abs(actual.origin.y - contentFrame.origin.y)

        if originDiff > 2 && widthDiff < 2 && heightDiff < 2 {
            // Retry position once (some Electron apps ignore first AXPosition right after unhide)
            shellDrivingUntil = Date().addingTimeInterval(0.20)
            AccessibilityHelper.setWindowCocoaFrame(window, cocoaRect: contentFrame, setSize: true)
        } else if heightDiff > 2 || widthDiff > 2 {
            // App enforced a minimum size; sync our shell cleanly to match actual frame
            syncWorkspaceFromAppFrame(actual)
        }
    }

    private func hideOtherManagedApps(except activeBundleID: String) {
        guard SettingsStore.shared.settings.hideInactiveManagedApps else { return }
        for app in SettingsStore.shared.apps {
            guard app.bundleIdentifier != activeBundleID, !app.isDetached else { continue }
            if let running = app.runningApplication(), !running.isHidden {
                running.hide()
            }
        }
    }

    private func hideAllManagedApps() {
        for app in SettingsStore.shared.apps where !app.isDetached {
            if let running = app.runningApplication(), !running.isHidden {
                running.hide()
            }
        }
    }

    private func hideStackedAppsOnMoveIfNeeded() {
        preSyncGen.bump()
        guard !didHideOthersForCurrentMove else { return }
        didHideOthersForCurrentMove = true
        guard SettingsStore.shared.settings.hideInactiveManagedApps else { return }
        suppressExternalActivationUntil = Date().addingTimeInterval(0.40)

        let activeBundle = selectedApp?.bundleIdentifier
        let toHide = SettingsStore.shared.apps
            .filter { $0.bundleIdentifier != activeBundle && !$0.isDetached }
            .compactMap { $0.runningApplication() }
            .filter { !$0.isHidden }

        guard !toHide.isEmpty else { return }
        // Hide off the main thread so CADisplayLink never drops even a single frame on drag start!
        DispatchQueue.global(qos: .utility).async {
            for running in toHide {
                running.hide()
            }
        }
    }

    // MARK: - Re-align & Window Controls (Normal Window Behavior)

    func realignActiveApp() {
        guard hasAccessibilityPermission, let app = selectedApp, !app.isDetached else { return }
        guard let running = app.runningApplication() else {
            selectApp(app)
            return
        }
        let cached = cachedMainWindows[running.processIdentifier]?.element
        guard let mainWin = AccessibilityHelper.findMainWindow(for: running, cachedWindow: cached, preferredFrame: contentFrame) else {
            selectApp(app)
            return
        }
        cachedMainWindows[running.processIdentifier] = AXElementBox(mainWin)
        shellDrivingUntil = Date().addingTimeInterval(0.30)
        if running.isHidden { running.unhide() }
        if AccessibilityHelper.isWindowMinimized(mainWin) { AccessibilityHelper.unminimizeWindow(mainWin) }
        applyContentFrame(to: mainWin)
        running.activate(options: [])
        AccessibilityHelper.raiseWindow(mainWin)
        sidebarController?.orderBesideActiveApp()
    }

    /// Toggles maximize-to-visible-screen (green traffic light), avoiding macOS native fullscreen space isolation.
    func toggleMaximize() {
        let screen = screenForWorkspace()
        let visible = screen.visibleFrame

        if isMaximized, let previous = preMaximizeFrame {
            isMaximized = false
            workspaceFrame = previous
            preMaximizeFrame = nil
        } else {
            preMaximizeFrame = workspaceFrame
            isMaximized = true
            workspaceFrame = visible
        }

        if let activeBundle = selectedApp?.bundleIdentifier {
            hideOtherManagedApps(except: activeBundle)
        }
        shellDrivingUntil = Date().addingTimeInterval(0.35)
        applyFramesToOwnWindows()
        snapActiveAppToContentFrame(raise: false)
        scheduleSaveWorkspaceFrame()
    }

    /// Yellow traffic light: minimizes sidebar & hides all managed chat apps together.
    func minimizeWorkspace() {
        selectionEpoch &+= 1
        preSyncGen.bump()
        launchPollTask?.cancel()
        launchPollTask = nil
        vsyncDisplayLink?.isPaused = true
        hideAllManagedApps()
        stageController?.window?.orderOut(nil)
        sidebarController?.window?.miniaturize(nil)
    }

    func handleSidebarDeminiaturized() {
        isWorkspaceHidden = false
        vsyncDisplayLink?.isPaused = false
        if let app = selectedApp {
            selectApp(app, allowAutoLaunch: false)
        }
    }

    func handleSidebarChangedScreen() {
        let wasPaused = vsyncDisplayLink?.isPaused ?? false
        installVSyncDisplayLink()
        vsyncDisplayLink?.isPaused = wasPaused
    }

    /// Red traffic light / Global Hotkey when visible: hides the entire workspace cleanly without quitting chat apps.
    func hideWorkspace() {
        isWorkspaceHidden = true
        selectionEpoch &+= 1
        preSyncGen.bump()
        launchPollTask?.cancel()
        launchPollTask = nil
        vsyncDisplayLink?.isPaused = true
        hideAllManagedApps()
        stageController?.window?.orderOut(nil)
        sidebarController?.window?.orderOut(nil)
    }

    func showWorkspace() {
        isWorkspaceHidden = false
        vsyncDisplayLink?.isPaused = false
        applyFramesToOwnWindows()
        if let win = sidebarController?.window, win.isMiniaturized {
            win.deminiaturize(nil)
        }
        sidebarController?.showWindow(nil)

        if !hasAccessibilityPermission {
            updateStageState(.needsAccessibility)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        if let app = selectedApp {
            selectApp(app, allowAutoLaunch: false)
        } else if let first = SettingsStore.shared.apps.first {
            selectApp(first, allowAutoLaunch: false)
        } else {
            updateStageState(.noAppsConfigured)
        }
    }

    func toggleWorkspaceVisibility() {
        if isWorkspaceHidden || (sidebarController?.window?.isMiniaturized == true) {
            showWorkspace()
            return
        }

        // If either ChatDeck or the currently selected managed app is frontmost -> hide!
        let frontBundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let selfBundle = Bundle.main.bundleIdentifier ?? "com.chatdeck.app"
        let isFront = (frontBundle == selfBundle) || (frontBundle != nil && frontBundle == selectedApp?.bundleIdentifier)

        if isFront {
            hideWorkspace()
        } else {
            showWorkspace()
        }
    }

    /// Called when user clicks ChatDeck in the Dock or Cmd+Tabs to ChatDeck.
    func handleChatDeckBecameActive() {
        guard !isAuxiliaryWindowOpen else { return }

        // Never interrupt an active drag or our own background-hide transitions!
        if Date() < suppressExternalActivationUntil || isLiveDragActive || (NSEvent.pressedMouseButtons & 1) != 0 {
            return
        }

        // If the user clicked directly inside our sidebar or stage window (e.g. to drag or click a button),
        // don't immediately steal focus away mid-interaction.
        if let event = NSApp.currentEvent,
           event.type == .leftMouseDown || event.type == .rightMouseDown {
            let winNum = event.windowNumber
            if winNum == sidebarController?.window?.windowNumber || winNum == stageController?.window?.windowNumber {
                return
            }
        }

        // If workspace is already visible with a healthy active app, just bring it forward without freezing VSYNC!
        if !isWorkspaceHidden,
           sidebarController?.window?.isMiniaturized != true,
           stageState == .hidden,
           let app = selectedApp, !app.isDetached,
           let running = app.runningApplication(), !running.isHidden {
            suppressExternalActivationUntil = Date().addingTimeInterval(0.35)
            running.activate(options: [])
            if let win = observedWindow {
                AccessibilityHelper.raiseWindow(win)
            }
            sidebarController?.orderBesideActiveApp()
            return
        }

        showWorkspace()
    }

    // MARK: - Bidirectional Sync (Sidebar / Stage <-> Active Chat App)

    func handleSidebarFrameChanged(_ newSidebarFrame: CGRect, isResize: Bool) {
        guard !isProgrammaticWindowUpdate else { return }
        isMaximized = false
        preMaximizeFrame = nil

        let newHeight = max(AppSettings.minimumHeight, newSidebarFrame.height)
        workspaceFrame = CGRect(
            x: newSidebarFrame.origin.x,
            y: newSidebarFrame.origin.y,
            width: workspaceFrame.width,
            height: newHeight
        )
        shellDrivingUntil = Date().addingTimeInterval(0.15)

        // Keep stage aligned if visible
        if stageState != .hidden {
            isProgrammaticWindowUpdate = true
            if isResize {
                stageController?.window?.setFrame(contentFrame, display: false, animate: false)
            } else {
                stageController?.window?.setFrameOrigin(contentFrame.origin)
            }
            isProgrammaticWindowUpdate = false
        }

        // Hide any stacked background apps once when starting to move/resize sidebar so they don't peek out behind
        hideStackedAppsOnMoveIfNeeded()

        // Fast coalesced path: push to background serial AX queue (never blocks sidebar drag loop or builds backlog!)
        if hasAccessibilityPermission,
           let mainWin = observedWindow,
           let app = selectedApp, !app.isDetached {
            if observedWindowResizable {
                let axRect = AccessibilityHelper.cocoaToAX(contentFrame)
                axPusher.push(window: mainWin, axOrigin: axRect.origin, size: isResize ? axRect.size : nil)
            } else {
                applyContentFrame(to: mainWin)
            }
        } else {
            snapActiveAppToContentFrame(raise: false, updateSize: isResize)
        }

        scheduleSaveWorkspaceFrame()
    }

    func handleStageFrameChanged(_ newStageFrame: CGRect) {
        guard !isProgrammaticWindowUpdate else { return }
        isMaximized = false
        preMaximizeFrame = nil

        let clampedW = max(AppSettings.minimumContentWidth, newStageFrame.width)
        let clampedH = max(AppSettings.minimumHeight, newStageFrame.height)
        workspaceFrame = CGRect(
            x: newStageFrame.origin.x - sidebarWidth,
            y: newStageFrame.origin.y,
            width: sidebarWidth + clampedW,
            height: clampedH
        )
        shellDrivingUntil = Date().addingTimeInterval(0.30)

        isProgrammaticWindowUpdate = true
        sidebarController?.fastUpdateFrame(sidebarFrame)
        isProgrammaticWindowUpdate = false
        scheduleSaveWorkspaceFrame()
    }

    private func snapActiveAppToContentFrame(raise: Bool, updateSize: Bool = true) {
        guard hasAccessibilityPermission,
              let app = selectedApp, !app.isDetached,
              let running = app.runningApplication(),
              !running.isHidden else { return }

        let pid = running.processIdentifier
        let cached = cachedMainWindows[pid]?.element
        guard let mainWin = AccessibilityHelper.findMainWindow(for: running, cachedWindow: cached, preferredFrame: contentFrame) else {
            return
        }
        cachedMainWindows[pid] = AXElementBox(mainWin)

        if AccessibilityHelper.isWindowResizable(mainWin) {
            AccessibilityHelper.setWindowCocoaFrame(mainWin, cocoaRect: contentFrame, setSize: updateSize)
        } else {
            applyContentFrame(to: mainWin)
        }
        if raise {
            AccessibilityHelper.raiseWindow(mainWin)
        }
    }

    private func syncWorkspaceFromAppFrame(_ appCocoaFrame: CGRect, persist: Bool = true) {
        guard appCocoaFrame.width >= 300, appCocoaFrame.height >= 280 else { return }
        let proposed = CGRect(
            x: appCocoaFrame.origin.x - sidebarWidth,
            y: appCocoaFrame.origin.y,
            width: appCocoaFrame.width + sidebarWidth,
            height: appCocoaFrame.height
        )

        let delta = abs(proposed.origin.x - workspaceFrame.origin.x)
            + abs(proposed.origin.y - workspaceFrame.origin.y)
            + abs(proposed.width - workspaceFrame.width)
            + abs(proposed.height - workspaceFrame.height)
        guard delta >= 0.25 else { return }

        workspaceFrame = proposed
        isProgrammaticWindowUpdate = true
        sidebarController?.fastUpdateFrame(sidebarFrame)
        if stageState != .hidden {
            stageController?.window?.setFrame(contentFrame, display: false, animate: false)
        }
        isProgrammaticWindowUpdate = false

        if persist {
            scheduleSaveWorkspaceFrame()
        } else {
            didMoveDuringLiveDrag = true
        }
    }

    private func applyFramesToOwnWindows() {
        isProgrammaticWindowUpdate = true
        sidebarController?.fastUpdateFrame(sidebarFrame)
        if stageState != .hidden {
            stageController?.window?.setFrame(contentFrame, display: true)
        }
        isProgrammaticWindowUpdate = false
    }

    private func updateStageState(_ newState: StageState) {
        stageState = newState
        if newState == .hidden {
            stageController?.window?.orderOut(nil)
        } else {
            isProgrammaticWindowUpdate = true
            stageController?.window?.setFrame(contentFrame, display: true)
            isProgrammaticWindowUpdate = false
            stageController?.orderBesideSidebar()
        }
    }

    private func screenForWorkspace() -> NSScreen {
        let center = CGPoint(x: workspaceFrame.midX, y: workspaceFrame.midY)
        return NSScreen.screens.first(where: { $0.frame.contains(center) })
            ?? NSScreen.main
            ?? NSScreen.screens.first!
    }

    // MARK: - AXObserver (Tracks Active App Move / Resize / Close)

    private func attachAXObserver(for pid: pid_t, window: AXUIElement) {
        if observedPID == pid, let existing = observedWindow, CFEqual(existing, window) {
            if observedWindowID == nil {
                observedWindowID = AccessibilityHelper.cgWindowID(for: window, pid: pid)
            }
            return
        }
        detachAXObserver()

        var observer: AXObserver?
        let callback: AXObserverCallback = { _, _, notification, _ in
            let notifName = notification as String
            DispatchQueue.main.async {
                WindowOrchestrator.shared.handleAXNotification(notifName)
            }
        }

        let err = AXObserverCreate(pid, callback, &observer)
        guard err == .success, let observer else { return }

        let appElement = AXUIElementCreateApplication(pid)
        AXObserverAddNotification(observer, window, kAXMovedNotification as CFString, nil)
        AXObserverAddNotification(observer, window, kAXResizedNotification as CFString, nil)
        AXObserverAddNotification(observer, window, kAXUIElementDestroyedNotification as CFString, nil)
        AXObserverAddNotification(observer, window, kAXWindowMiniaturizedNotification as CFString, nil)
        AXObserverAddNotification(observer, appElement, kAXWindowCreatedNotification as CFString, nil)

        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        self.axObserver = observer
        self.observedPID = pid
        self.observedWindow = window
        self.observedWindowID = AccessibilityHelper.cgWindowID(for: window, pid: pid)
        self.observedWindowResizable = AccessibilityHelper.isWindowResizable(window)
    }

    private func detachAXObserver() {
        if let observer = axObserver {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        axObserver = nil
        observedPID = nil
        observedWindow = nil
        observedWindowID = nil
        observedWindowResizable = true
    }

    private func handleAXNotification(_ notification: String) {
        guard hasAccessibilityPermission, !isWorkspaceHidden else { return }

        switch notification {
        case kAXMovedNotification, kAXResizedNotification:
            if !syncFromLiveWindowServer(persist: !isLiveDragActive) {
                syncFromObservedWindowIfNeeded()
            }
        case kAXUIElementDestroyedNotification:
            if let pid = observedPID {
                cachedMainWindows.removeValue(forKey: pid)
            }
            detachAXObserver()
            if let app = selectedApp, !app.isDetached {
                if let running = app.runningApplication(),
                   let replacement = AccessibilityHelper.findMainWindow(for: running, cachedWindow: nil, preferredFrame: contentFrame) {
                    cachedMainWindows[running.processIdentifier] = AXElementBox(replacement)
                    attachAXObserver(for: running.processIdentifier, window: replacement)
                } else if app.runningApplication() != nil {
                    updateStageState(.noWindow(app))
                } else {
                    updateStageState(.notRunning(app))
                }
            }
        case kAXWindowMiniaturizedNotification:
            if let app = selectedApp, !app.isDetached {
                updateStageState(.noWindow(app))
            }
        case kAXWindowCreatedNotification:
            // E.g. user finished scanning QR code and real main window appeared!
            if let app = selectedApp, !app.isDetached, let running = app.runningApplication() {
                let currentIsNonResizable = !observedWindowResizable || (observedWindow == nil)
                if stageState != .hidden || currentIsNonResizable {
                    if let newMain = AccessibilityHelper.findMainWindow(for: running, cachedWindow: nil, preferredFrame: contentFrame),
                       AccessibilityHelper.isWindowResizable(newMain) {
                        cachedMainWindows[running.processIdentifier] = AXElementBox(newMain)
                        attachAndFocusRunningApp(app, running: running, previousApp: nil)
                    }
                }
            }
        default:
            break
        }
    }

    private func syncFromObservedWindowIfNeeded() {
        guard Date() > shellDrivingUntil, !isDraggingOwnWindow else { return }
        guard let window = observedWindow,
              let app = selectedApp, !app.isDetached,
              let running = app.runningApplication(), !running.isHidden else { return }

        guard observedWindowResizable else { return }
        guard let actualFrame = AccessibilityHelper.windowCocoaFrame(window) else { return }
        syncWorkspaceFromAppFrame(actualFrame, persist: !isLiveDragActive)
    }

    /// Ultra-fast (< 0.1ms) live bounds query directly from WindowServer (`CGWindowListCopyWindowInfo`).
    /// Never stalls on the target app's main thread during live titlebar drags or edge resizes.
    @discardableResult
    private func syncFromLiveWindowServer(persist: Bool) -> Bool {
        guard Date() > shellDrivingUntil, !isDraggingOwnWindow else { return false }
        guard !isWorkspaceHidden, observedWindowResizable, let wid = observedWindowID else { return false }
        guard let liveFrame = AccessibilityHelper.liveWindowCocoaFrame(windowID: wid) else { return false }
        syncWorkspaceFromAppFrame(liveFrame, persist: persist)
        return true
    }

    // MARK: - 120Hz Live Drag / Resize Tracking (Passive CGEventTap + Mouse Monitors + DispatchSourceTimer)

    private func installMouseTrackingMonitors() {
        installPassiveMouseEventTapIfPossible()

        // Local monitor tracks drags starting inside ChatDeck's own sidebar/stage
        if localMouseMonitor == nil {
            localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
                if event.type == .leftMouseDown {
                    self?.isDraggingOwnWindow = true
                    self?.didHideOthersForCurrentMove = false
                    self?.stopLiveDragTracking()
                } else if event.type == .leftMouseUp {
                    self?.isDraggingOwnWindow = false
                    self?.didHideOthersForCurrentMove = false
                }
                return event
            }
        }

        // Global monitor as reliable companion/fallback alongside passive CGEventTap
        if globalMouseMonitor == nil {
            globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
                Task { @MainActor in
                    switch event.type {
                    case .leftMouseDown:
                        self?.handleGlobalLeftMouseDown()
                    case .leftMouseDragged:
                        self?.handleGlobalLeftMouseDragged()
                    case .leftMouseUp:
                        self?.handleGlobalLeftMouseUp()
                    default:
                        break
                    }
                }
            }
        }
    }

    private func installPassiveMouseEventTapIfPossible() {
        guard mouseEventTap == nil, AccessibilityHelper.isTrusted else { return }

        let mask = CGEventMask(
            (1 << CGEventType.leftMouseDown.rawValue)
                | (1 << CGEventType.leftMouseDragged.rawValue)
                | (1 << CGEventType.leftMouseUp.rawValue)
        )

        let callback: CGEventTapCallBack = { _, type, event, _ in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                DispatchQueue.main.async {
                    WindowOrchestrator.shared.reEnableMouseEventTap()
                }
                return Unmanaged.passUnretained(event)
            }

            let qLoc = event.location
            MainActor.assumeIsolated {
                let cocoaPt = CGPoint(x: qLoc.x, y: AccessibilityHelper.primaryScreenHeight() - qLoc.y)
                switch type {
                case .leftMouseDown:
                    WindowOrchestrator.shared.handleGlobalLeftMouseDown(at: cocoaPt)
                case .leftMouseDragged:
                    WindowOrchestrator.shared.handleGlobalLeftMouseDragged(at: cocoaPt)
                case .leftMouseUp:
                    WindowOrchestrator.shared.handleGlobalLeftMouseUp()
                default:
                    break
                }
            }
            return Unmanaged.passUnretained(event)
        }

        // Use .defaultTap (uses Accessibility permission, whereas .listenOnly requires Input Monitoring).
        // We return the event untouched immediately so there is zero interference with mouse input.
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .tailAppendEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: nil
        ) else {
            return
        }

        mouseEventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        mouseEventTapSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func reEnableMouseEventTap() {
        if let tap = mouseEventTap {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }

    private func removeMouseTrackingMonitors() {
        if let monitor = globalMouseMonitor {
            NSEvent.removeMonitor(monitor)
            globalMouseMonitor = nil
        }
        if let monitor = localMouseMonitor {
            NSEvent.removeMonitor(monitor)
            localMouseMonitor = nil
        }
        if let source = mouseEventTapSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            mouseEventTapSource = nil
        }
        if let tap = mouseEventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            mouseEventTap = nil
        }
    }

    private func isPointInOwnWindows(_ screenPoint: CGPoint) -> Bool {
        if let sidebarWin = sidebarController?.window, sidebarWin.isVisible,
           sidebarWin.frame.insetBy(dx: -4, dy: -4).contains(screenPoint) {
            return true
        }
        if stageState != .hidden,
           let stageWin = stageController?.window, stageWin.isVisible,
           stageWin.frame.insetBy(dx: -4, dy: -4).contains(screenPoint) {
            return true
        }
        return false
    }

    private func handleGlobalLeftMouseDown(at point: CGPoint? = nil) {
        guard hasAccessibilityPermission, !isWorkspaceHidden else { return }
        didHideOthersForCurrentMove = false
        lockedGrabOffset = nil

        let pt = point ?? NSEvent.mouseLocation
        if isPointInOwnWindows(pt) {
            isDraggingOwnWindow = true
            stopLiveDragTracking()
            return
        }
        isDraggingOwnWindow = false

        // Spin up 250Hz tracking if click is on/near active chat window (with edge margin for resize handles)
        let activeHitRect = contentFrame.insetBy(dx: -24, dy: -24)
        if activeHitRect.contains(pt), let wid = observedWindowID, observedWindowResizable {
            shellDrivingUntil = .distantPast
            dragStartMouse = pt
            dragStartAppFrame = AccessibilityHelper.liveWindowCocoaFrame(windowID: wid) ?? contentFrame
            startLiveDragTracking()
        }
    }

    private func handleGlobalLeftMouseDragged(at point: CGPoint? = nil) {
        guard hasAccessibilityPermission, !isWorkspaceHidden, !isDraggingOwnWindow else { return }
        let pt = point ?? NSEvent.mouseLocation

        if !isLiveDragActive {
            // Handles 3-finger trackpad drags or drags where mouseDown started just outside
            if !isPointInOwnWindows(pt), let wid = observedWindowID, observedWindowResizable {
                shellDrivingUntil = .distantPast
                dragStartMouse = pt
                dragStartAppFrame = AccessibilityHelper.liveWindowCocoaFrame(windowID: wid) ?? contentFrame
                startLiveDragTracking()
            } else {
                return
            }
        }
        syncDuringLiveDrag(mousePoint: pt)
    }

    private func handleGlobalLeftMouseUp() {
        isDraggingOwnWindow = false
        didHideOthersForCurrentMove = false
        lockedGrabOffset = nil
        guard isLiveDragActive else { return }

        _ = syncFromLiveWindowServer(persist: false)
        // Catch any final macOS snap/settle frames right after release, then stop high-frequency timer
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { [weak self] in
            self?.syncFromLiveWindowServer(persist: false)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.065) { [weak self] in
            guard let self else { return }
            _ = self.syncFromLiveWindowServer(persist: false)
            if self.didMoveDuringLiveDrag {
                self.didMoveDuringLiveDrag = false
                self.scheduleSaveWorkspaceFrame()
            }
            if (NSEvent.pressedMouseButtons & 1) == 0 {
                self.stopLiveDragTracking()
            }
        }
    }

    /// Combines direct WindowServer live bounds (~0.08ms) with zero-frame predictive titlebar lock:
    /// once we confirm the window is tracking the cursor 1:1 (pure titlebar drag, not text selection or resize),
    /// we move the sidebar in lockstep with the cursor on the EXACT same frame (clamped to WindowServer bounds
    /// whenever hitting the menu bar / screen edges!).
    private func syncDuringLiveDrag(mousePoint: CGPoint) {
        guard Date() > shellDrivingUntil, !isDraggingOwnWindow else { return }
        guard !isWorkspaceHidden, observedWindowResizable, let wid = observedWindowID else { return }
        guard let liveFrame = AccessibilityHelper.liveWindowCocoaFrame(windowID: wid) else { return }

        let movedX = abs(liveFrame.origin.x - dragStartAppFrame.origin.x)
        let movedY = abs(liveFrame.origin.y - dragStartAppFrame.origin.y)
        let resizedW = abs(liveFrame.width - dragStartAppFrame.width)
        let resizedH = abs(liveFrame.height - dragStartAppFrame.height)
        let didChange = movedX > 0.5 || movedY > 0.5 || resizedW > 0.5 || resizedH > 0.5

        if didChange {
            hideStackedAppsOnMoveIfNeeded()
        }

        if resizedW > 0.5 || resizedH > 0.5 {
            // Resizing window — follow exact WindowServer live bounds directly
            lockedGrabOffset = nil
            syncWorkspaceFromAppFrame(liveFrame, persist: false)
            return
        }

        if didChange && lockedGrabOffset == nil {
            // Verify 1:1 titlebar drag: window displacement matches mouse displacement
            let winDX = liveFrame.origin.x - dragStartAppFrame.origin.x
            let winDY = liveFrame.origin.y - dragStartAppFrame.origin.y
            let mouseDX = mousePoint.x - dragStartMouse.x
            let mouseDY = mousePoint.y - dragStartMouse.y
            if abs(winDX - mouseDX) < 6 && abs(winDY - mouseDY) < 6 {
                lockedGrabOffset = CGPoint(
                    x: dragStartAppFrame.origin.x - dragStartMouse.x,
                    y: dragStartAppFrame.origin.y - dragStartMouse.y
                )
            }
        }

        if let offset = lockedGrabOffset {
            let predX = mousePoint.x + offset.x
            let predY = mousePoint.y + offset.y
            // Clamp to WindowServer liveFrame if target window hit menu bar / screen boundary and stopped moving
            let finalX = abs(predX - liveFrame.origin.x) <= 14 ? predX : liveFrame.origin.x
            let finalY = abs(predY - liveFrame.origin.y) <= 14 ? predY : liveFrame.origin.y
            let targetFrame = CGRect(x: finalX, y: finalY, width: liveFrame.width, height: liveFrame.height)
            syncWorkspaceFromAppFrame(targetFrame, persist: false)
        } else if didChange {
            syncWorkspaceFromAppFrame(liveFrame, persist: false)
        }
    }

    private func startLiveDragTracking() {
        guard !isLiveDragActive else { return }
        isLiveDragActive = true
        didMoveDuringLiveDrag = false

        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
        timer.schedule(deadline: .now(), repeating: .milliseconds(4), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.isDraggingOwnWindow || !self.isLiveDragActive {
                    return
                }
                self.syncDuringLiveDrag(mousePoint: NSEvent.mouseLocation)
            }
        }
        timer.resume()
        liveDragTimer = timer
    }

    private func stopLiveDragTracking() {
        isLiveDragActive = false
        liveDragTimer?.cancel()
        liveDragTimer = nil
    }

    // MARK: - Hardware VSYNC Tracking (120Hz/144Hz CADisplayLink + 10µs CGSGetWindowBounds)

    private func installVSyncDisplayLink() {
        removeVSyncDisplayLink()
        guard let window = sidebarController?.window else { return }
        let link = window.displayLink(target: self, selector: #selector(vsyncTick(_:)))
        link.add(to: .main, forMode: .common)
        link.isPaused = false
        vsyncDisplayLink = link
    }

    private func removeVSyncDisplayLink() {
        vsyncDisplayLink?.invalidate()
        vsyncDisplayLink = nil
    }

    @objc private func vsyncTick(_ link: CADisplayLink) {
        guard hasAccessibilityPermission, !isWorkspaceHidden, !isDraggingOwnWindow else { return }
        guard Date() > shellDrivingUntil else { return }
        guard observedWindowResizable, let wid = observedWindowID else { return }

        // If active mouse drag has locked a predictive titlebar offset, use cursor-locked prediction;
        // otherwise read exact WindowServer live bounds in ~10 microseconds (0.01ms)!
        if isLiveDragActive {
            syncDuringLiveDrag(mousePoint: NSEvent.mouseLocation)
            return
        }

        guard let liveFrame = AccessibilityHelper.liveWindowCocoaFrame(windowID: wid) else { return }
        let delta = abs(liveFrame.origin.x - contentFrame.origin.x)
            + abs(liveFrame.origin.y - contentFrame.origin.y)
            + abs(liveFrame.width - contentFrame.width)
            + abs(liveFrame.height - contentFrame.height)

        if delta >= 0.25 {
            syncWorkspaceFromAppFrame(liveFrame, persist: false)
            hideStackedAppsOnMoveIfNeeded()
            lastExternalMoveTime = CFAbsoluteTimeGetCurrent()
            needsPersistAfterExternalMove = true
        } else if needsPersistAfterExternalMove,
                  CFAbsoluteTimeGetCurrent() - lastExternalMoveTime > 0.14 {
            needsPersistAfterExternalMove = false
            didHideOthersForCurrentMove = false
            scheduleSaveWorkspaceFrame()
        }
    }

    // MARK: - Lightweight Idle Watchdog (Detects Window Close / Reopen)

    private func startIdleWatchdog() {
        trackingTimer?.invalidate()
        trackingTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.idleWatchdogTick()
            }
        }
    }

    private func idleWatchdogTick() {
        guard hasAccessibilityPermission, !isWorkspaceHidden else { return }
        guard launchPollTask == nil else { return }
        guard let app = selectedApp, !app.isDetached, let running = app.runningApplication() else { return }
        guard Date() > shellDrivingUntil, !isDraggingOwnWindow, !isLiveDragActive else { return }

        if let window = observedWindow, observedPID == running.processIdentifier {
            if AccessibilityHelper.windowCocoaFrame(window) == nil {
                cachedMainWindows.removeValue(forKey: running.processIdentifier)
                detachAXObserver()
                if let replacement = AccessibilityHelper.findMainWindow(for: running, cachedWindow: nil, preferredFrame: contentFrame) {
                    cachedMainWindows[running.processIdentifier] = AXElementBox(replacement)
                    attachAXObserver(for: running.processIdentifier, window: replacement)
                } else {
                    updateStageState(.noWindow(app))
                }
            }
        } else if observedWindow == nil, stageState != .hidden && stageState != .needsAccessibility {
            if let found = AccessibilityHelper.findMainWindow(for: running, cachedWindow: nil, preferredFrame: contentFrame),
               !AccessibilityHelper.isWindowMinimized(found) {
                attachAndFocusRunningApp(app, running: running, previousApp: nil)
            }
        }
    }

    // MARK: - NSWorkspace Notifications (External Activations / Launch / Quit)

    private func observeWorkspaceNotifications() {
        let nc = NSWorkspace.shared.notificationCenter

        workspaceObservers.append(
            nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] notif in
                guard let running = notif.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                Task { @MainActor in
                    self?.handleExternalAppActivated(running)
                }
            }
        )

        workspaceObservers.append(
            nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.refreshRunningApps()
                }
            }
        )

        workspaceObservers.append(
            nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] notif in
                guard let terminated = notif.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                Task { @MainActor in
                    self?.handleAppTerminated(terminated)
                }
            }
        )
    }

    private func handleExternalAppActivated(_ running: NSRunningApplication) {
        guard hasAccessibilityPermission else { return }
        guard let bundleID = running.bundleIdentifier else { return }

        // Did the user activate one of our managed chat apps externally (Dock / Notification / Cmd+Tab)?
        guard let managed = SettingsStore.shared.apps.first(where: { $0.bundleIdentifier == bundleID }) else {
            return
        }
        guard !managed.isDetached else { return }

        // Reject stale late-finishing unhides (notably Qt WeChat 4.x finishing ~480ms after user already switched away!)
        if let cancelUntil = cancelledUnhides[bundleID], Date() < cancelUntil, selectedApp?.bundleIdentifier != bundleID {
            DispatchQueue.global(qos: .utility).async { running.hide() }
            if let current = selectedApp, let curRun = current.runningApplication() {
                suppressExternalActivationUntil = Date().addingTimeInterval(0.35)
                curRun.activate(options: [])
                if let curWin = observedWindow {
                    AccessibilityHelper.raiseWindow(curWin)
                }
                sidebarController?.orderBesideActiveApp()
            }
            return
        }

        // If we just initiated this activation ourselves:
        if Date() < suppressExternalActivationUntil {
            if selectedApp?.bundleIdentifier == bundleID {
                sidebarController?.orderBesideActiveApp()
            } else if let current = selectedApp, let curRun = current.runningApplication(), !curRun.isHidden {
                // Unexpected app jumped to front during our switch — immediately restore the actually selected app!
                curRun.activate(options: [])
                if let curWin = observedWindow {
                    AccessibilityHelper.raiseWindow(curWin)
                }
                sidebarController?.orderBesideActiveApp()
            }
            return
        }

        // User clicked a notification or Dock icon for this chat app!
        // Seamlessly bring ChatDeck's sidebar right alongside it and switch active tab!
        let isSwitchingToDifferentApp = (selectedAppID != managed.id)
        selectedAppID = managed.id
        SettingsStore.shared.settings.lastSelectedBundleID = managed.bundleIdentifier

        if isWorkspaceHidden {
            isWorkspaceHidden = false
            vsyncDisplayLink?.isPaused = false
            applyFramesToOwnWindows()
        }
        if let win = sidebarController?.window, win.isMiniaturized {
            win.deminiaturize(nil)
        }

        let pid = running.processIdentifier
        let cached = cachedMainWindows[pid]?.element
        if let mainWin = AccessibilityHelper.findMainWindow(for: running, cachedWindow: cached, preferredFrame: contentFrame) {
            cachedMainWindows[pid] = AXElementBox(mainWin)
            if stageState != .hidden {
                updateStageState(.hidden)
            }

            let mouseIsDown = (NSEvent.pressedMouseButtons & 1) != 0
            // Only snap to contentFrame when switching to a DIFFERENT managed app (and not mid-drag!).
            // If it's already the active app, never yank it back or freeze VSYNC tracking!
            if isSwitchingToDifferentApp && !mouseIsDown,
               AccessibilityHelper.isWindowResizable(mainWin),
               let curFrame = AccessibilityHelper.windowCocoaFrame(mainWin) {
                let diff = abs(curFrame.origin.x - contentFrame.origin.x)
                    + abs(curFrame.origin.y - contentFrame.origin.y)
                    + abs(curFrame.width - contentFrame.width)
                    + abs(curFrame.height - contentFrame.height)
                if diff > 4 {
                    shellDrivingUntil = Date().addingTimeInterval(0.25)
                    AccessibilityHelper.setWindowCocoaFrame(mainWin, cocoaRect: contentFrame, setSize: true)
                }
            }

            attachAXObserver(for: pid, window: mainWin)
            sidebarController?.orderBesideActiveApp()
        } else {
            sidebarController?.orderBesideActiveApp()
        }
    }

    private func handleAppTerminated(_ terminated: NSRunningApplication) {
        cachedMainWindows.removeValue(forKey: terminated.processIdentifier)
        if observedPID == terminated.processIdentifier {
            detachAXObserver()
        }
        refreshRunningApps()

        if let current = selectedApp, current.bundleIdentifier == terminated.bundleIdentifier {
            updateStageState(.notRunning(current))
        }
    }

    private func refreshRunningApps() {
        let running = Set(
            NSWorkspace.shared.runningApplications
                .filter { !$0.isTerminated }
                .compactMap(\.bundleIdentifier)
        )
        if runningBundleIDs != running {
            runningBundleIDs = running
        }
    }

    // MARK: - Accessibility Permission Watcher & Settings Observer

    private func startPermissionWatcher() {
        permissionTimer?.invalidate()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let trusted = AccessibilityHelper.isTrusted
                if trusted != self.hasAccessibilityPermission {
                    self.hasAccessibilityPermission = trusted
                    if trusted {
                        HotkeyManager.shared.installEventTapIfPossible()
                        self.installPassiveMouseEventTapIfPossible()
                        DockBadgeMonitor.shared.pollOnce()
                        if let app = self.selectedApp ?? SettingsStore.shared.apps.first {
                            self.selectApp(app, allowAutoLaunch: false)
                        }
                    } else {
                        self.detachAXObserver()
                        self.updateStageState(.needsAccessibility)
                    }
                }
            }
        }
    }

    private func observeSettingsChanges() {
        SettingsStore.shared.$settings
            .dropFirst()
            .sink { [weak self] newSettings in
                guard let self else { return }
                let old = self.lastAppliedSettingsSnapshot
                self.lastAppliedSettingsSnapshot = newSettings

                if old.globalToggleShortcut != newSettings.globalToggleShortcut
                    || old.switchModifier != newSettings.switchModifier
                    || old.switchShortcutGlobal != newSettings.switchShortcutGlobal {
                    HotkeyManager.shared.reload()
                }
                if old.syncCombinedDockBadge != newSettings.syncCombinedDockBadge {
                    DockBadgeMonitor.shared.pollOnce()
                }
                if abs(old.sidebarWidth - newSettings.sidebarWidth) > 0.5 {
                    self.applyFramesToOwnWindows()
                    self.snapActiveAppToContentFrame(raise: false)
                }
            }
            .store(in: &cancellables)

        SettingsStore.shared.$apps
            .dropFirst()
            .sink { [weak self] apps in
                guard let self else { return }
                self.refreshRunningApps()
                if let currentID = self.selectedAppID, !apps.contains(where: { $0.id == currentID }) {
                    if let first = apps.first {
                        self.selectApp(first, allowAutoLaunch: false)
                    } else {
                        self.selectedAppID = nil
                        self.detachAXObserver()
                        self.updateStageState(.noAppsConfigured)
                    }
                }
            }
            .store(in: &cancellables)
    }

    // MARK: - Context Menu Actions

    func quitManagedApp(_ app: ManagedApp) {
        app.runningApplication()?.terminate()
    }

    func toggleDetachApp(_ app: ManagedApp) {
        SettingsStore.shared.toggleDetached(app)
        if let updated = SettingsStore.shared.apps.first(where: { $0.id == app.id }) {
            if updated.isDetached {
                if selectedAppID == updated.id {
                    detachAXObserver()
                    updateStageState(.detached(updated))
                }
                updated.runningApplication()?.unhide()
            } else if selectedAppID == updated.id {
                selectApp(updated, allowAutoLaunch: false)
            }
        }
    }
}
