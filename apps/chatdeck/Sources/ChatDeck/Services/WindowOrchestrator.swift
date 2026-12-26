import AppKit
import ApplicationServices
import ChatDeckCore
import Combine
import Foundation
import QuartzCore

/// Serializes, coalesces, and cancels background AX frame updates so slow Electron/Qt targets never
/// block the sidebar's main thread, accumulate stale lag backlogs, or overwrite a newer drag/switch.
private final class AXFramePusher: @unchecked Sendable {
    struct Request {
        let cancelEpoch: UInt64
        let window: AXUIElement
        let cocoaRect: CGRect
        let setSize: Bool
        let fullSettle: Bool
        let centerOnly: Bool
    }

    private let queue: DispatchQueue
    private let lock = NSLock()
    private var pending: Request?
    private var isScheduled = false
    private var isExecuting = false
    private var cancelEpoch: UInt64 = 0

    init(label: String) {
        self.queue = DispatchQueue(label: label, qos: .userInteractive)
    }

    var isIdle: Bool {
        lock.lock()
        let idle = (pending == nil && !isExecuting)
        lock.unlock()
        return idle
    }

    func cancelAll() {
        lock.lock()
        cancelEpoch &+= 1
        pending = nil
        lock.unlock()
    }

    func push(window: AXUIElement, cocoaRect: CGRect, setSize: Bool, fullSettle: Bool, centerOnly: Bool = false) {
        lock.lock()
        let epoch = cancelEpoch
        pending = Request(
            cancelEpoch: epoch,
            window: window,
            cocoaRect: cocoaRect,
            setSize: setSize,
            fullSettle: fullSettle,
            centerOnly: centerOnly
        )
        let shouldSchedule = !isScheduled
        if shouldSchedule { isScheduled = true }
        lock.unlock()

        if shouldSchedule {
            queue.async { [weak self] in
                self?.drain()
            }
        }
    }

    private func isCancelled(_ epoch: UInt64) -> Bool {
        lock.lock()
        let cancelled = (epoch != cancelEpoch)
        lock.unlock()
        return cancelled
    }

    private func drain() {
        while true {
            lock.lock()
            guard let work = pending else {
                isExecuting = false
                isScheduled = false
                lock.unlock()
                return
            }
            pending = nil
            if work.cancelEpoch != cancelEpoch {
                lock.unlock()
                continue
            }
            isExecuting = true
            lock.unlock()

            if work.centerOnly {
                if let currentSize = AccessibilityHelper.windowSize(work.window),
                   !isCancelled(work.cancelEpoch) {
                    let centered = CGRect(
                        x: round(work.cocoaRect.midX - currentSize.width / 2),
                        y: round(work.cocoaRect.midY - currentSize.height / 2),
                        width: currentSize.width,
                        height: currentSize.height
                    )
                    let axOrigin = AccessibilityHelper.cocoaToAX(centered).origin
                    _ = AccessibilityHelper.setWindowPosition(work.window, axPoint: axOrigin)
                }
            } else if work.fullSettle {
                let axRect = AccessibilityHelper.cocoaToAX(work.cocoaRect)
                let curSize = work.setSize ? AccessibilityHelper.windowSize(work.window) : nil
                let plan = WindowFrameApplyPlan.plan(currentSize: curSize, targetSize: axRect.size, setSize: work.setSize)
                switch plan {
                case .positionOnly:
                    if !isCancelled(work.cancelEpoch) {
                        _ = AccessibilityHelper.setWindowPosition(work.window, axPoint: axRect.origin)
                    }
                case .positionThenSize:
                    if !isCancelled(work.cancelEpoch) {
                        _ = AccessibilityHelper.setWindowPosition(work.window, axPoint: axRect.origin)
                    }
                    if !isCancelled(work.cancelEpoch) {
                        _ = AccessibilityHelper.setWindowSize(work.window, size: axRect.size)
                    }
                case .sizePositionSize:
                    if !isCancelled(work.cancelEpoch) {
                        _ = AccessibilityHelper.setWindowSize(work.window, size: axRect.size)
                    }
                    if !isCancelled(work.cancelEpoch) {
                        _ = AccessibilityHelper.setWindowPosition(work.window, axPoint: axRect.origin)
                    }
                    if !isCancelled(work.cancelEpoch) {
                        _ = AccessibilityHelper.setWindowSize(work.window, size: axRect.size)
                    }
                }
            } else {
                let axRect = AccessibilityHelper.cocoaToAX(work.cocoaRect)
                if !isCancelled(work.cancelEpoch) {
                    _ = AccessibilityHelper.setWindowPosition(work.window, axPoint: axRect.origin)
                }
                if work.setSize, !isCancelled(work.cancelEpoch) {
                    _ = AccessibilityHelper.setWindowSize(work.window, size: axRect.size)
                }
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
/// Uses `WindowSyncController` as the single authority for geometry ownership so sidebar drags,
/// app switches, and native chat-window drags never fight or oscillate between old and new positions.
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

    // MARK: - Geometry State (Single Authority via WindowSyncController)

    private let syncController: WindowSyncController
    private var preMaximizeFrame: CGRect?

    var sidebarWidth: CGFloat {
        CGFloat(SettingsStore.shared.settings.sidebarWidth)
    }

    var workspaceFrame: CGRect {
        syncController.workspaceFrame
    }

    var sidebarFrame: CGRect {
        syncController.sidebarFrame
    }

    var contentFrame: CGRect {
        syncController.contentFrame
    }

    var selectedApp: ManagedApp? {
        guard let id = selectedAppID else { return nil }
        return SettingsStore.shared.apps.first(where: { $0.id == id })
    }

    // MARK: - Sync & Tracking State

    private var suppressExternalActivationUntil: Date = .distantPast
    private var saveFrameWorkItem: DispatchWorkItem?
    private var launchPollTask: Task<Void, Never>?

    /// Cached main window AXUIElement per PID to avoid hijacking image previews / Mini Programs / popups.
    private var cachedMainWindows: [pid_t: AXElementBox] = [:]

    /// Active AXObserver watching the currently selected chat app.
    private var axObserver: AXObserver?
    private var observedPID: pid_t?
    private var observedWindow: AXUIElement?
    private var observedWindowID: CGWindowID?
    private var observedWindowResizable: Bool = true

    /// Mouse tracking: passive CGEventTap (primary) + local monitor (own window) + global monitor (fallback only).
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var mouseEventTap: CFMachPort?
    private var mouseEventTapSource: CFRunLoopSource?
    private var isMouseEventTapActive: Bool = false
    private var didHideOthersForCurrentMove = false

    private let axPusher = AXFramePusher(label: "com.chatdeck.axFramePusher")
    private let shadowAxPusher = AXFramePusher(label: "com.chatdeck.shadowAxFramePusher")
    private let preSyncQueue = DispatchQueue(label: "com.chatdeck.preSyncHidden", qos: .utility)
    private let preSyncGen = AtomicGeneration()
    private var selectionEpoch: Int = 0
    private var inFlightUnhides: Set<String> = []
    private var cancelledUnhides: [String: Date] = [:]
    /// Apps that refuse AX positioning while hidden (`Qt WeChat 4.x`): keep them unhidden behind the active
    /// native chat window and co-move them on `shadowAxPusher` so switching never flashes detached on old monitors.
    private let shadowTrackedBundles: Set<String> = ["com.tencent.xinWeChat"]
    private var disallowedHiddenPreSyncBundles: Set<String> = ["com.tencent.xinWeChat"]
    private var confirmedSilentHiddenSyncBundles: Set<String> = []
    private var lastAppliedSettingsSnapshot: AppSettings = SettingsStore.shared.settings

    /// Single hardware VSYNC displayLink (60Hz/120Hz/144Hz) running ~10µs `CGSGetWindowBounds`
    /// to drive `.settlingShell` convergence and silky `.followingApp` / `.idle` tracking.
    private var vsyncDisplayLink: CADisplayLink?

    private var permissionTimer: Timer?
    private var trackingTimer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var cancellables: Set<AnyCancellable> = []

    private var nowTime: TimeInterval {
        CFAbsoluteTimeGetCurrent()
    }

    private var isPrimaryMouseButtonDown: Bool {
        (NSEvent.pressedMouseButtons & 1) != 0
    }

    private var isOwnWindowInLiveResize: Bool {
        (sidebarController?.isInLiveResize ?? false) || (stageController?.isInLiveResize ?? false)
    }

    private var hasActiveNativeWindow: Bool {
        stageState == .hidden && observedWindow != nil && selectedApp?.isDetached != true
    }

    private override init() {
        let initialSidebarW = CGFloat(SettingsStore.shared.settings.sidebarWidth)
        let initialFrame = Self.computeInitialWorkspaceFrame(sidebarWidth: initialSidebarW)
        let config = WindowSyncConfig(
            minimumContentWidth: AppSettings.minimumContentWidth,
            minimumHeight: AppSettings.minimumHeight
        )
        self.syncController = WindowSyncController(
            workspaceFrame: initialFrame,
            sidebarWidth: initialSidebarW,
            config: config
        )
        super.init()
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
        applyFramesToOwnWindows(updateSidebar: true, updateStage: true)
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
        removeMouseTrackingMonitors()
        launchPollTask?.cancel()
        axPusher.cancelAll()
        shadowAxPusher.cancelAll()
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

    private static func computeInitialWorkspaceFrame(sidebarWidth: CGFloat) -> CGRect {
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? CGRect(x: 100, y: 100, width: 1440, height: 900)

        if let saved = SettingsStore.shared.settings.savedWorkspaceFrame?.cgRect,
           saved.width >= sidebarWidth + AppSettings.minimumContentWidth,
           saved.height >= AppSettings.minimumHeight,
           NSScreen.screens.contains(where: { $0.visibleFrame.intersects(saved) }) {
            return saved
        } else {
            let w = min(AppSettings.defaultWorkspaceSize.width, visible.width - 80)
            let h = min(AppSettings.defaultWorkspaceSize.height, visible.height - 80)
            let x = visible.midX - w / 2
            let y = visible.midY - h / 2
            return CGRect(x: round(x), y: round(y), width: round(w), height: round(h))
        }
    }

    private func scheduleSaveWorkspaceFrame(workspace: CGRect? = nil, content: CGRect? = nil) {
        saveFrameWorkItem?.cancel()
        let frameToSave = workspace ?? workspaceFrame
        let targetContent = content ?? contentFrame
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            SettingsStore.shared.settings.savedWorkspaceFrame = CodableRect(frameToSave)
            self.didHideOthersForCurrentMove = false
            // Only pre-sync hidden apps and verify shadow-tracked apps once workspace is cleanly idle
            if case .idle = self.syncController.mode {
                self.preSyncHiddenManagedApps(to: targetContent)
                self.verifyShadowCoTrackedApps(at: targetContent)
            }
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
            if disallowedHiddenPreSyncBundles.contains(app.bundleIdentifier)
                && !confirmedSilentHiddenSyncBundles.contains(app.bundleIdentifier) {
                continue
            }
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
                if let cur, WindowSyncController.frameDelta(cur, targetContent) <= 1.5 {
                    continue
                }

                guard gate.current == gen, entry.running.isHidden else { return }
                AccessibilityHelper.setWindowCocoaFrame(win, cocoaRect: targetContent, setSize: true)

                usleep(25_000)
                guard gate.current == gen else { return }
                if entry.running.isHidden, !entry.running.isTerminated {
                    let after = wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                        ?? AccessibilityHelper.windowCocoaFrame(win)
                    if let after, WindowSyncController.frameDelta(after, targetContent) > 2.0 {
                        AccessibilityHelper.setWindowCocoaFrame(win, cocoaRect: targetContent, setSize: true)
                    }
                }
            }
        }
    }

    /// Co-moves unhidden shadow-tracked apps (e.g. Qt WeChat 4.x) behind the active chat window on a separate
    /// coalescing AX queue so they stay aligned across monitors without ever being trapped hidden on an old screen.
    private func pushShadowCoTrackedApps(to targetContent: CGRect, setSize: Bool, fullSettle: Bool) {
        guard hasAccessibilityPermission, hasActiveNativeWindow else { return }
        let activeBundle = selectedApp?.bundleIdentifier

        for app in SettingsStore.shared.apps {
            guard app.bundleIdentifier != activeBundle, !app.isDetached else { continue }
            guard BackgroundWindowStrategy.strategy(
                forBundleID: app.bundleIdentifier,
                shadowTrackedBundles: shadowTrackedBundles,
                hasActiveNativeCoverWindow: true
            ) == .shadowCoTrack else {
                continue
            }
            guard let running = app.runningApplication(), !running.isHidden, !running.isTerminated else { continue }
            let pid = running.processIdentifier

            let win: AXUIElement?
            if let cached = cachedMainWindows[pid]?.element {
                win = cached
            } else if let found = AccessibilityHelper.findMainWindow(for: running, cachedWindow: nil, preferredFrame: targetContent) {
                cachedMainWindows[pid] = AXElementBox(found)
                win = found
            } else {
                win = nil
            }

            guard let mainWin = win, AccessibilityHelper.isWindowResizable(mainWin) else { continue }
            shadowAxPusher.push(
                window: mainWin,
                cocoaRect: targetContent,
                setSize: setSize,
                fullSettle: fullSettle,
                centerOnly: false
            )
        }
    }

    /// Post-settle cross-monitor verification for unhidden shadow-tracked apps (handles 1x <-> 2x DPI rescaling,
    /// hides if the active window shrank smaller than the shadow app's minimum size, and preserves Z-order).
    private func verifyShadowCoTrackedApps(at targetContent: CGRect) {
        guard hasAccessibilityPermission, hasActiveNativeWindow else { return }
        let activeBundle = selectedApp?.bundleIdentifier
        let activeWID = observedWindowID
        let epoch = selectionEpoch

        var entries: [(running: NSRunningApplication, windowBox: AXElementBox, wid: CGWindowID?)] = []
        for app in SettingsStore.shared.apps {
            guard app.bundleIdentifier != activeBundle, !app.isDetached else { continue }
            guard BackgroundWindowStrategy.strategy(
                forBundleID: app.bundleIdentifier,
                shadowTrackedBundles: shadowTrackedBundles,
                hasActiveNativeCoverWindow: true
            ) == .shadowCoTrack else {
                continue
            }
            guard let running = app.runningApplication(), !running.isHidden, !running.isTerminated else { continue }
            let pid = running.processIdentifier
            guard let win = AccessibilityHelper.findMainWindow(
                for: running,
                cachedWindow: cachedMainWindows[pid]?.element,
                preferredFrame: targetContent
            ) else {
                continue
            }
            let box = AXElementBox(win)
            cachedMainWindows[pid] = box
            guard AccessibilityHelper.isWindowResizable(win) else { continue }
            let wid = AccessibilityHelper.cgWindowID(for: win, pid: pid)
            entries.append((running, box, wid))
        }
        guard !entries.isEmpty else { return }

        let gen = preSyncGen.current
        let gate = preSyncGen
        preSyncQueue.async { [weak self] in
            for entry in entries {
                guard gate.current == gen, !entry.running.isHidden, !entry.running.isTerminated else { return }
                let win = entry.windowBox.element

                let cur = entry.wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                    ?? AccessibilityHelper.windowCocoaFrame(win)
                if let cur, WindowSyncController.frameDelta(cur, targetContent) > 2.0 {
                    AccessibilityHelper.setWindowCocoaFrame(win, cocoaRect: targetContent, setSize: true)
                    usleep(35_000)
                }

                guard gate.current == gen, !entry.running.isHidden, !entry.running.isTerminated else { return }
                let after = entry.wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                    ?? AccessibilityHelper.windowCocoaFrame(win)

                if let after, WindowSyncController.frameDelta(after, targetContent) > 2.5 {
                    AccessibilityHelper.setWindowCocoaFrame(win, cocoaRect: targetContent, setSize: true)
                    usleep(25_000)
                }

                guard gate.current == gen, !entry.running.isHidden, !entry.running.isTerminated else { return }
                let finalFrame = entry.wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                    ?? AccessibilityHelper.windowCocoaFrame(win)

                // If the active window is smaller than WeChat's minimum size, hide WeChat so its edge never peeks out.
                if let finalFrame,
                   BackgroundWindowStrategy.shouldHideShadowWindowForOverflow(
                       actualSize: finalFrame.size,
                       targetSize: targetContent.size
                   ) {
                    entry.running.hide()
                    continue
                }

                // Ensure the shadow app never floated above the active window during a cross-DPI move.
                if let activeWID, let shadowWID = entry.wid,
                   let aboveList = CGWindowListCopyWindowInfo([.optionOnScreenAboveWindow], activeWID) as? [[String: Any]],
                   aboveList.contains(where: { ($0[kCGWindowNumber as String] as? UInt32) == shadowWID }) {
                    DispatchQueue.main.async {
                        guard let self, self.selectionEpoch == epoch, let activeWin = self.observedWindow else { return }
                        AccessibilityHelper.raiseWindow(activeWin)
                        self.sidebarController?.orderBesideActiveApp()
                    }
                }
            }
        }
    }

    // MARK: - Sync Action Executor

    private func executeSyncActions(_ actions: [WindowSyncAction]) {
        for action in actions {
            switch action {
            case .cancelAppPushes:
                axPusher.cancelAll()
                shadowAxPusher.cancelAll()

            case .hideStackedAppsIfNeeded:
                hideStackedAppsOnMoveIfNeeded()

            case .applyOwnWindows(_, let targetSidebar, let targetContent, let updateSidebar, let updateStage):
                applyFramesToOwnWindows(
                    sidebarTarget: targetSidebar,
                    contentTarget: targetContent,
                    updateSidebar: updateSidebar,
                    updateStage: updateStage
                )
                if updateSidebar, case .followingApp = syncController.mode {
                    pushShadowCoTrackedApps(to: targetContent, setSize: false, fullSettle: false)
                }

            case .pushActiveApp(_, let targetContent, let setSize, let fullSettle):
                pushActiveAppFrame(targetContent, setSize: setSize, fullSettle: fullSettle)
                pushShadowCoTrackedApps(to: targetContent, setSize: setSize, fullSettle: fullSettle)

            case .refreshActiveAppHandle:
                refreshObservedMainWindowHandle()

            case .schedulePersistWorkspace(let ws, let content):
                pushShadowCoTrackedApps(to: content, setSize: true, fullSettle: true)
                scheduleSaveWorkspaceFrame(workspace: ws, content: content)
            }
        }
    }

    private func currentObservedAppLiveFrame() -> CGRect? {
        guard let wid = observedWindowID else {
            return observedWindow.flatMap { AccessibilityHelper.windowCocoaFrame($0) }
        }
        return AccessibilityHelper.liveWindowCocoaFrame(windowID: wid)
            ?? observedWindow.flatMap { AccessibilityHelper.windowCocoaFrame($0) }
    }

    private func pushActiveAppFrame(_ targetContent: CGRect, setSize: Bool, fullSettle: Bool) {
        guard hasAccessibilityPermission, stageState == .hidden else { return }
        guard let app = selectedApp, !app.isDetached else { return }

        var targetWindow = observedWindow
        if targetWindow == nil,
           let running = app.runningApplication(),
           !running.isHidden {
            let pid = running.processIdentifier
            let cached = cachedMainWindows[pid]?.element
            if let found = AccessibilityHelper.findMainWindow(for: running, cachedWindow: cached, preferredFrame: targetContent) {
                cachedMainWindows[pid] = AXElementBox(found)
                attachAXObserver(for: pid, window: found)
                targetWindow = found
            }
        }

        guard let mainWin = targetWindow else { return }

        if observedWindowResizable {
            axPusher.push(
                window: mainWin,
                cocoaRect: targetContent,
                setSize: setSize,
                fullSettle: fullSettle,
                centerOnly: false
            )
        } else {
            axPusher.push(
                window: mainWin,
                cocoaRect: targetContent,
                setSize: false,
                fullSettle: false,
                centerOnly: true
            )
        }
    }

    private func refreshObservedMainWindowHandle() {
        guard hasAccessibilityPermission,
              let app = selectedApp, !app.isDetached,
              let running = app.runningApplication(),
              !running.isHidden else { return }

        let pid = running.processIdentifier
        if let fresh = AccessibilityHelper.findMainWindow(for: running, cachedWindow: nil, preferredFrame: contentFrame) {
            cachedMainWindows[pid] = AXElementBox(fresh)
            attachAXObserver(for: pid, window: fresh)
        }
    }

    // MARK: - Window Commands (Reset / Realign / Maximize / Minimize / Hide)

    func resetWindowToCenter() {
        isMaximized = false
        preMaximizeFrame = nil
        preSyncGen.bump()
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? CGRect(x: 100, y: 100, width: 1440, height: 900)
        let w = min(AppSettings.defaultWorkspaceSize.width, visible.width - 80)
        let h = min(AppSettings.defaultWorkspaceSize.height, visible.height - 80)
        let centered = CGRect(
            x: round(visible.midX - w / 2),
            y: round(visible.midY - h / 2),
            width: round(w),
            height: round(h)
        )

        let preFrame = currentObservedAppLiveFrame()
        let actions = syncController.beginProgrammaticShellMove(
            newWorkspaceFrame: centered,
            preMoveAppFrame: preFrame,
            isAppSwitch: false,
            pushToActiveApp: hasActiveNativeWindow,
            initialPush: true,
            now: nowTime
        )
        executeSyncActions(actions)

        if let mainWin = observedWindow, hasActiveNativeWindow {
            AccessibilityHelper.raiseWindow(mainWin)
        }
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

        // Cancel any background pre-sync, queued AX pushes, and in-flight poll tasks immediately
        selectionEpoch &+= 1
        preSyncGen.bump()
        launchPollTask?.cancel()
        launchPollTask = nil
        saveFrameWorkItem?.cancel()

        // Guard workspaceFrame during the entire async switch/unhide flow
        executeSyncActions(syncController.beginPendingAppAttach(now: nowTime))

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
        DockBadgeMonitor.shared.pollOnce()

        if isWorkspaceHidden {
            isWorkspaceHidden = false
            vsyncDisplayLink?.isPaused = false
            sidebarController?.showWindow(nil)
        }

        guard hasAccessibilityPermission else {
            syncController.resetToIdle(observedAppFrame: nil)
            updateStageState(.needsAccessibility)
            return
        }

        if app.isDetached {
            detachAXObserver()
            syncController.resetToIdle(observedAppFrame: nil)
            updateStageState(.detached(app))
            if let running = app.runningApplication() {
                running.unhide()
                running.activate(options: [])
            }
            return
        }

        guard app.isInstalled else {
            detachAXObserver()
            syncController.resetToIdle(observedAppFrame: nil)
            updateStageState(.notInstalled(app))
            hideOtherManagedApps(except: app.bundleIdentifier)
            return
        }

        guard let running = app.runningApplication() else {
            detachAXObserver()
            if shouldAutoLaunch {
                launchAndAttach(app, previousApp: previousApp)
            } else {
                syncController.resetToIdle(observedAppFrame: nil)
                updateStageState(.notRunning(app))
                hideOtherManagedApps(except: app.bundleIdentifier)
            }
            return
        }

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
            syncController.resetToIdle(observedAppFrame: nil)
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
                    self.syncController.resetToIdle(observedAppFrame: nil)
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
                self.syncController.resetToIdle(observedAppFrame: nil)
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
        suppressExternalActivationUntil = Date().addingTimeInterval(0.65)
        executeSyncActions(syncController.beginPendingAppAttach(now: nowTime))

        let wasHidden = running.isHidden
        let pid = running.processIdentifier
        let cached = cachedMainWindows[pid]?.element

        if wasHidden {
            // ZERO-FLASH HIDDEN SWITCH:
            // Even for Qt WeChat 4.x, the user JUST clicked this app so attempting a pre-unhide move is 100% safe:
            // if the app moves silently while hidden, we record that capability and unhide directly at `contentFrame`!
            let liveHiddenWin = AccessibilityHelper.findMainWindow(for: running, cachedWindow: cached, preferredFrame: contentFrame)
            let preWin = liveHiddenWin ?? cached

            if let preWin {
                cachedMainWindows[pid] = AXElementBox(preWin)
                let wid = AccessibilityHelper.cgWindowID(for: preWin, pid: pid)
                let cur = wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                    ?? AccessibilityHelper.windowCocoaFrame(preWin)
                let alreadyAligned = cur.map { WindowSyncController.frameDelta($0, contentFrame) <= 2.0 } ?? false

                if alreadyAligned {
                    inFlightUnhides.insert(app.bundleIdentifier)
                    running.unhide()
                    completeAttach(
                        app: app,
                        running: running,
                        mainWin: preWin,
                        preMoveFrame: cur,
                        alreadyVerifiedAligned: true,
                        epoch: epoch
                    )
                    return
                }

                // Move position FIRST while STILL hidden, wait briefly (~24ms) for WindowServer commit, THEN unhide!
                applyContentFrameSync(to: preWin)
                launchPollTask?.cancel()
                launchPollTask = Task { [weak self] in
                    guard let self else { return }
                    var movedWhileHidden = false
                    for _ in 0..<8 {
                        try? await Task.sleep(nanoseconds: 3_000_000)
                        if Task.isCancelled || self.selectionEpoch != epoch { return }
                        let nowFr = wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                            ?? AccessibilityHelper.windowCocoaFrame(preWin)
                        if let nowFr, WindowSyncController.frameDelta(nowFr, self.contentFrame) <= 2.5 {
                            movedWhileHidden = true
                            break
                        }
                    }

                    guard !Task.isCancelled, self.selectionEpoch == epoch else { return }

                    // If the app accepted our pre-move WITHOUT unhiding itself, unlock background silent pre-sync for it!
                    if movedWhileHidden && running.isHidden {
                        self.confirmedSilentHiddenSyncBundles.insert(app.bundleIdentifier)
                        self.disallowedHiddenPreSyncBundles.remove(app.bundleIdentifier)
                    }

                    self.inFlightUnhides.insert(app.bundleIdentifier)
                    if running.isHidden {
                        running.unhide()
                    }

                    if movedWhileHidden {
                        self.launchPollTask = nil
                        self.completeAttach(
                            app: app,
                            running: running,
                            mainWin: preWin,
                            preMoveFrame: cur,
                            alreadyVerifiedAligned: true,
                            epoch: epoch
                        )
                        return
                    }

                    // Immediate 0ms position-first push right after unhide before entering tight 3ms settle poll
                    self.applyContentFrameSync(to: preWin)
                    await self.snapAndActivateAfterUnhide(
                        app: app,
                        running: running,
                        previousApp: previousApp,
                        preferredCachedWindow: preWin,
                        preferredWID: wid,
                        epoch: epoch
                    )
                }
                return
            }

            // No cached or live hidden window handle yet: unhide silently and run tight 3ms snap-before-raise!
            inFlightUnhides.insert(app.bundleIdentifier)
            running.unhide()
            launchPollTask?.cancel()
            launchPollTask = Task { [weak self] in
                await self?.snapAndActivateAfterUnhide(
                    app: app,
                    running: running,
                    previousApp: previousApp,
                    preferredCachedWindow: nil,
                    preferredWID: nil,
                    epoch: epoch
                )
            }
            return
        }

        if let mainWin = AccessibilityHelper.findMainWindow(for: running, cachedWindow: cached, preferredFrame: contentFrame) {
            let wid = AccessibilityHelper.cgWindowID(for: mainWin, pid: pid)
            let preFrame = wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                ?? AccessibilityHelper.windowCocoaFrame(mainWin)
            completeAttach(
                app: app,
                running: running,
                mainWin: mainWin,
                preMoveFrame: preFrame,
                alreadyVerifiedAligned: false,
                epoch: epoch
            )
            return
        }

        reopenOrShowNoWindow(app: app, running: running, previousApp: previousApp, epoch: epoch)
    }

    private func snapAndActivateAfterUnhide(
        app: ManagedApp,
        running: NSRunningApplication,
        previousApp: ManagedApp?,
        preferredCachedWindow: AXUIElement?,
        preferredWID: CGWindowID?,
        epoch: Int
    ) async {
        let pid = running.processIdentifier

        // Phase 1: Ultra-fast cached-handle push (3ms cadence, 10µs CGSGetWindowBounds verification)
        // avoids heavy 20-IPC AXWindows enumeration on the critical path right after `running.unhide()`.
        if let fastWin = preferredCachedWindow ?? cachedMainWindows[pid]?.element {
            let wid = preferredWID ?? AccessibilityHelper.cgWindowID(for: fastWin, pid: pid)
            let preFrame = wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                ?? AccessibilityHelper.windowCocoaFrame(fastWin)
            if AccessibilityHelper.isWindowResizable(fastWin) {
                for attempt in 0..<24 {
                    if Task.isCancelled || selectionEpoch != epoch { return }
                    let nowFr = wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                        ?? AccessibilityHelper.windowCocoaFrame(fastWin)
                    if let nowFr, WindowSyncController.frameDelta(nowFr, contentFrame) <= 2.5 {
                        cachedMainWindows[pid] = AXElementBox(fastWin)
                        launchPollTask = nil
                        completeAttach(
                            app: app,
                            running: running,
                            mainWin: fastWin,
                            preMoveFrame: preFrame,
                            alreadyVerifiedAligned: true,
                            epoch: epoch
                        )
                        return
                    }
                    if attempt % 2 == 0 {
                        applyContentFrameSync(to: fastWin)
                    }
                    try? await Task.sleep(nanoseconds: 3_000_000)
                }
            }
        }

        // Phase 2: Full live `AXWindows` discovery & genuine alignment wait before raising/activating.
        for _ in 0..<80 {
            if Task.isCancelled || selectionEpoch != epoch { return }
            let c = cachedMainWindows[pid]?.element
            if let found = AccessibilityHelper.findMainWindow(for: running, cachedWindow: c, preferredFrame: contentFrame) {
                cachedMainWindows[pid] = AXElementBox(found)
                let wid = AccessibilityHelper.cgWindowID(for: found, pid: pid)
                let preFrame = wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                    ?? AccessibilityHelper.windowCocoaFrame(found)

                var didAlign = false
                if AccessibilityHelper.isWindowResizable(found) {
                    applyContentFrameSync(to: found)
                    for step in 0..<40 {
                        try? await Task.sleep(nanoseconds: 4_000_000)
                        if Task.isCancelled || selectionEpoch != epoch { return }
                        let nowFr = wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                            ?? AccessibilityHelper.windowCocoaFrame(found)
                        if let nowFr, WindowSyncController.frameDelta(nowFr, contentFrame) <= 2.5 {
                            didAlign = true
                            break
                        }
                        if step % 3 == 2 {
                            applyContentFrameSync(to: found)
                        }
                    }
                } else {
                    applyContentFrameSync(to: found)
                    didAlign = true
                }

                guard !Task.isCancelled, selectionEpoch == epoch else { return }
                launchPollTask = nil
                completeAttach(
                    app: app,
                    running: running,
                    mainWin: found,
                    preMoveFrame: preFrame,
                    alreadyVerifiedAligned: didAlign,
                    epoch: epoch
                )
                return
            }
            try? await Task.sleep(nanoseconds: 5_000_000)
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
            syncController.resetToIdle(observedAppFrame: nil)
            updateStageState(.noWindow(app))
            hideOtherManagedApps(except: app.bundleIdentifier)
        }
    }

    private func completeAttach(
        app: ManagedApp,
        running: NSRunningApplication,
        mainWin: AXUIElement,
        preMoveFrame: CGRect?,
        alreadyVerifiedAligned: Bool,
        epoch: Int
    ) {
        guard selectionEpoch == epoch else { return }
        let pid = running.processIdentifier
        cachedMainWindows[pid] = AXElementBox(mainWin)

        if AccessibilityHelper.isWindowMinimized(mainWin) {
            AccessibilityHelper.unminimizeWindow(mainWin)
        }

        let wid = AccessibilityHelper.cgWindowID(for: mainWin, pid: pid)
        let currentFrame = wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
            ?? AccessibilityHelper.windowCocoaFrame(mainWin)
        let needsSnap: Bool = alreadyVerifiedAligned
            ? false
            : (currentFrame.map { WindowSyncController.frameDelta($0, contentFrame) > 1.5 } ?? true)

        if needsSnap {
            // Snap BEHIND current front window first, wait briefly for WindowServer commit, THEN raise!
            applyContentFrameSync(to: mainWin)
            launchPollTask?.cancel()
            launchPollTask = Task { [weak self] in
                guard let self else { return }
                for _ in 0..<6 {
                    try? await Task.sleep(nanoseconds: 8_000_000)
                    if Task.isCancelled || self.selectionEpoch != epoch { return }
                    let nowFr = wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                        ?? AccessibilityHelper.windowCocoaFrame(mainWin)
                    if let nowFr, WindowSyncController.frameDelta(nowFr, self.contentFrame) <= 2.5 {
                        break
                    }
                }
                guard !Task.isCancelled, self.selectionEpoch == epoch else { return }
                self.launchPollTask = nil
                self.finalizeAttachFocus(
                    app: app,
                    running: running,
                    mainWin: mainWin,
                    preMoveFrame: preMoveFrame ?? currentFrame,
                    needsInitialPush: false,
                    epoch: epoch
                )
            }
            return
        }

        finalizeAttachFocus(
            app: app,
            running: running,
            mainWin: mainWin,
            preMoveFrame: preMoveFrame ?? currentFrame,
            needsInitialPush: false,
            epoch: epoch
        )
    }

    private func finalizeAttachFocus(
        app: ManagedApp,
        running: NSRunningApplication,
        mainWin: AXUIElement,
        preMoveFrame: CGRect?,
        needsInitialPush: Bool,
        epoch: Int
    ) {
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

        // If the user started dragging the sidebar mid-unhide, keep `.draggingShell` active and push the latest frame.
        if case .draggingShell = syncController.mode {
            pushActiveAppFrame(contentFrame, setSize: true, fullSettle: false)
            return
        }

        // Enter `.settlingShell(isAppSwitch: true)` with a fresh stability hold so if Qt/Electron
        // tries to snap back to its cached pre-hide position after activate(), VSYNC catches and re-pushes it!
        let currentLive = currentObservedAppLiveFrame()
        let stillOffTarget = currentLive.map { WindowSyncController.frameDelta($0, contentFrame) > 2.5 } ?? true
        let actions = syncController.beginProgrammaticShellMove(
            newWorkspaceFrame: nil,
            preMoveAppFrame: preMoveFrame,
            isAppSwitch: true,
            pushToActiveApp: true,
            initialPush: needsInitialPush || stillOffTarget,
            now: nowTime
        )
        executeSyncActions(actions)
    }

    /// Used strictly while preparing a hidden/background window before raising it.
    private func applyContentFrameSync(to window: AXUIElement) {
        let resizable = AccessibilityHelper.isWindowResizable(window)
        if resizable {
            AccessibilityHelper.setWindowCocoaFrame(window, cocoaRect: contentFrame, setSize: true)
        } else if let currentSize = AccessibilityHelper.windowSize(window) {
            let centered = CGRect(
                x: round(contentFrame.midX - currentSize.width / 2),
                y: round(contentFrame.midY - currentSize.height / 2),
                width: currentSize.width,
                height: currentSize.height
            )
            AccessibilityHelper.setWindowCocoaFrame(window, cocoaRect: centered, setSize: false)
        }
    }

    private func hideOtherManagedApps(except activeBundleID: String, keepShadowTracked: Bool = false) {
        guard SettingsStore.shared.settings.hideInactiveManagedApps else { return }
        for app in SettingsStore.shared.apps {
            guard app.bundleIdentifier != activeBundleID, !app.isDetached else { continue }
            if keepShadowTracked && BackgroundWindowStrategy.strategy(
                forBundleID: app.bundleIdentifier,
                shadowTrackedBundles: shadowTrackedBundles,
                hasActiveNativeCoverWindow: hasActiveNativeWindow
            ) == .shadowCoTrack {
                continue
            }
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
        let hasCover = hasActiveNativeWindow
        let toHide = SettingsStore.shared.apps
            .filter { app in
                guard app.bundleIdentifier != activeBundle && !app.isDetached else { return false }
                return BackgroundWindowStrategy.strategy(
                    forBundleID: app.bundleIdentifier,
                    shadowTrackedBundles: shadowTrackedBundles,
                    hasActiveNativeCoverWindow: hasCover
                ) == .hideAndPreSync
            }
            .compactMap { $0.runningApplication() }
            .filter { !$0.isHidden }

        guard !toHide.isEmpty else { return }
        DispatchQueue.global(qos: .userInteractive).async {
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
        attachAXObserver(for: running.processIdentifier, window: mainWin)

        if running.isHidden { running.unhide() }
        if AccessibilityHelper.isWindowMinimized(mainWin) { AccessibilityHelper.unminimizeWindow(mainWin) }

        let preFrame = currentObservedAppLiveFrame()
        let actions = syncController.beginProgrammaticShellMove(
            newWorkspaceFrame: nil,
            preMoveAppFrame: preFrame,
            isAppSwitch: false,
            pushToActiveApp: true,
            initialPush: true,
            now: nowTime
        )
        executeSyncActions(actions)

        running.activate(options: [])
        AccessibilityHelper.raiseWindow(mainWin)
        sidebarController?.orderBesideActiveApp()
    }

    /// Toggles maximize-to-visible-screen (green traffic light), avoiding macOS native fullscreen space isolation.
    func toggleMaximize() {
        preSyncGen.bump()
        let screen = screenForWorkspace()
        let visible = screen.visibleFrame

        let nextWorkspace: CGRect
        if isMaximized, let previous = preMaximizeFrame {
            isMaximized = false
            nextWorkspace = previous
            preMaximizeFrame = nil
        } else {
            preMaximizeFrame = workspaceFrame
            isMaximized = true
            nextWorkspace = visible
        }

        if let activeBundle = selectedApp?.bundleIdentifier {
            hideOtherManagedApps(except: activeBundle, keepShadowTracked: hasActiveNativeWindow)
        }

        let preFrame = currentObservedAppLiveFrame()
        let actions = syncController.beginProgrammaticShellMove(
            newWorkspaceFrame: nextWorkspace,
            preMoveAppFrame: preFrame,
            isAppSwitch: false,
            pushToActiveApp: hasActiveNativeWindow,
            initialPush: true,
            now: nowTime
        )
        executeSyncActions(actions)
    }

    /// Yellow traffic light: minimizes sidebar & hides all managed chat apps together.
    func minimizeWorkspace() {
        selectionEpoch &+= 1
        preSyncGen.bump()
        launchPollTask?.cancel()
        launchPollTask = nil
        axPusher.cancelAll()
        shadowAxPusher.cancelAll()
        syncController.resetToIdle(observedAppFrame: nil)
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
        axPusher.cancelAll()
        shadowAxPusher.cancelAll()
        syncController.resetToIdle(observedAppFrame: nil)
        vsyncDisplayLink?.isPaused = true
        hideAllManagedApps()
        stageController?.window?.orderOut(nil)
        sidebarController?.window?.orderOut(nil)
    }

    func showWorkspace() {
        isWorkspaceHidden = false
        vsyncDisplayLink?.isPaused = false
        applyFramesToOwnWindows(updateSidebar: true, updateStage: true)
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

        // Never interrupt an active drag, active follow, or our own transitions!
        if Date() < suppressExternalActivationUntil || isPrimaryMouseButtonDown {
            return
        }
        switch syncController.mode {
        case .draggingShell, .followingApp, .settlingShell:
            return
        case .idle:
            break
        }

        if let event = NSApp.currentEvent,
           event.type == .leftMouseDown || event.type == .rightMouseDown {
            let winNum = event.windowNumber
            if winNum == sidebarController?.window?.windowNumber || winNum == stageController?.window?.windowNumber {
                return
            }
        }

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

    // MARK: - Bidirectional Sync Callbacks (Sidebar / Stage)

    func handleSidebarWillStartLiveResize() {
        preSyncGen.bump()
        let actions = syncController.beginOwnWindowInteraction(
            isLiveResize: true,
            isStageWindow: false,
            currentAppFrame: currentObservedAppLiveFrame(),
            now: nowTime
        )
        executeSyncActions(actions)
    }

    func handleSidebarDidEndLiveResize() {
        let actions = syncController.endOwnWindowInteraction(
            hasActiveNativeWindow: hasActiveNativeWindow,
            now: nowTime
        )
        executeSyncActions(actions)
    }

    func handleStageWillStartLiveResize() {
        preSyncGen.bump()
        let actions = syncController.beginOwnWindowInteraction(
            isLiveResize: true,
            isStageWindow: true,
            currentAppFrame: nil,
            now: nowTime
        )
        executeSyncActions(actions)
    }

    func handleStageDidEndLiveResize() {
        let actions = syncController.endOwnWindowInteraction(
            hasActiveNativeWindow: false,
            now: nowTime
        )
        executeSyncActions(actions)
    }

    func handleSidebarFrameChanged(_ newSidebarFrame: CGRect, isResize: Bool) {
        let actions = syncController.handleSidebarFrameChanged(
            newSidebarFrame,
            isResize: isResize,
            isMouseDown: isPrimaryMouseButtonDown,
            isInLiveResize: isOwnWindowInLiveResize,
            currentAppFrame: currentObservedAppLiveFrame(),
            now: nowTime
        )
        guard !actions.isEmpty else { return }
        isMaximized = false
        preMaximizeFrame = nil
        executeSyncActions(actions)
    }

    func handleStageFrameChanged(_ newStageFrame: CGRect) {
        let actions = syncController.handleStageFrameChanged(
            newStageFrame,
            isMouseDown: isPrimaryMouseButtonDown,
            isInLiveResize: isOwnWindowInLiveResize,
            now: nowTime
        )
        guard !actions.isEmpty else { return }
        isMaximized = false
        preMaximizeFrame = nil
        executeSyncActions(actions)
    }

    private func applyFramesToOwnWindows(
        sidebarTarget: CGRect? = nil,
        contentTarget: CGRect? = nil,
        updateSidebar: Bool,
        updateStage: Bool
    ) {
        var actualSidebar: CGRect?
        var actualStage: CGRect?

        if updateSidebar, let sidebarController {
            actualSidebar = sidebarController.fastUpdateFrame(sidebarTarget ?? sidebarFrame)
        }
        if updateStage, stageState != .hidden, let stageController {
            actualStage = stageController.fastUpdateFrame(contentTarget ?? contentFrame, display: false)
        }
        syncController.noteProgrammaticOwnWindowFrames(
            sidebarActual: actualSidebar,
            stageActual: actualStage
        )
    }

    private func updateStageState(_ newState: StageState) {
        stageState = newState
        if newState == .hidden {
            stageController?.window?.orderOut(nil)
        } else {
            let actualStage = stageController?.fastUpdateFrame(contentFrame, display: true)
            syncController.noteProgrammaticOwnWindowFrames(sidebarActual: nil, stageActual: actualStage)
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
            observedWindowResizable = AccessibilityHelper.isWindowResizable(window)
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
            let liveFrame = currentObservedAppLiveFrame()
            let actions = syncController.handleAXExternalAppMoved(
                liveFrame: liveFrame,
                isActiveAppResizable: observedWindowResizable,
                now: nowTime
            )
            executeSyncActions(actions)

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
                    syncController.noteObservedAppBaseline(currentObservedAppLiveFrame())
                } else if app.runningApplication() != nil {
                    syncController.resetToIdle(observedAppFrame: nil)
                    updateStageState(.noWindow(app))
                } else {
                    syncController.resetToIdle(observedAppFrame: nil)
                    updateStageState(.notRunning(app))
                }
            }

        case kAXWindowMiniaturizedNotification:
            if let app = selectedApp, !app.isDetached {
                syncController.resetToIdle(observedAppFrame: nil)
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

    // MARK: - Pointer Tracking (Passive CGEventTap + Own-Window Local Monitor + Fallback Global Monitor)

    private func installMouseTrackingMonitors() {
        installPassiveMouseEventTapIfPossible()

        if localMouseMonitor == nil {
            localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
                guard let self else { return event }
                if event.type == .leftMouseDown {
                    let winNum = event.windowNumber
                    let isSidebar = (winNum == self.sidebarController?.window?.windowNumber)
                    let isStage = (winNum == self.stageController?.window?.windowNumber)
                    if isSidebar || isStage {
                        self.didHideOthersForCurrentMove = false
                        let actions = self.syncController.beginOwnWindowInteraction(
                            isLiveResize: false,
                            isStageWindow: isStage,
                            currentAppFrame: self.currentObservedAppLiveFrame(),
                            now: self.nowTime
                        )
                        self.executeSyncActions(actions)
                    }
                } else if event.type == .leftMouseUp {
                    self.didHideOthersForCurrentMove = false
                    let actions = self.syncController.endOwnWindowInteraction(
                        hasActiveNativeWindow: self.hasActiveNativeWindow,
                        now: self.nowTime
                    )
                    self.executeSyncActions(actions)
                }
                return event
            }
        }

        // Fallback global monitor: strictly skipped while passive CGEventTap is active (prevents duplicate/stale events!)
        if globalMouseMonitor == nil {
            globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
                let pt = NSEvent.mouseLocation
                let type = event.type
                let deliver = {
                    guard let self, !self.isMouseEventTapActive else { return }
                    switch type {
                    case .leftMouseDown:
                        self.handleGlobalLeftMouseDown(at: pt)
                    case .leftMouseDragged:
                        self.handleGlobalLeftMouseDragged(at: pt)
                    case .leftMouseUp:
                        self.handleGlobalLeftMouseUp()
                    default:
                        break
                    }
                }
                if Thread.isMainThread {
                    MainActor.assumeIsolated { deliver() }
                } else {
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { deliver() }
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
        isMouseEventTapActive = true
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        mouseEventTapSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func reEnableMouseEventTap() {
        if let tap = mouseEventTap {
            CGEvent.tapEnable(tap: tap, enable: true)
            isMouseEventTapActive = true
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
        isMouseEventTapActive = false
    }

    private func ownWindowKind(containing screenPoint: CGPoint) -> (isOwn: Bool, isStage: Bool) {
        if let sidebarWin = sidebarController?.window, sidebarWin.isVisible,
           sidebarWin.frame.insetBy(dx: -4, dy: -4).contains(screenPoint) {
            return (true, false)
        }
        if stageState != .hidden,
           let stageWin = stageController?.window, stageWin.isVisible,
           stageWin.frame.insetBy(dx: -4, dy: -4).contains(screenPoint) {
            return (true, true)
        }
        return (false, false)
    }

    private func handleGlobalLeftMouseDown(at point: CGPoint) {
        guard hasAccessibilityPermission, !isWorkspaceHidden else { return }
        didHideOthersForCurrentMove = false

        let own = ownWindowKind(containing: point)
        if own.isOwn {
            let actions = syncController.beginOwnWindowInteraction(
                isLiveResize: false,
                isStageWindow: own.isStage,
                currentAppFrame: currentObservedAppLiveFrame(),
                now: nowTime
            )
            executeSyncActions(actions)
            return
        }

        syncController.handlePointerDownOutsideOwnWindows(
            at: point,
            activeAppLiveFrame: hasActiveNativeWindow ? currentObservedAppLiveFrame() : nil,
            isActiveAppResizable: hasActiveNativeWindow && observedWindowResizable,
            now: nowTime
        )
    }

    private func handleGlobalLeftMouseDragged(at point: CGPoint) {
        guard hasAccessibilityPermission, !isWorkspaceHidden else { return }
        let actions = syncController.handlePointerDraggedOutsideOwnWindows(
            at: point,
            activeAppLiveFrame: hasActiveNativeWindow ? currentObservedAppLiveFrame() : nil,
            isActiveAppResizable: hasActiveNativeWindow && observedWindowResizable,
            now: nowTime
        )
        executeSyncActions(actions)
    }

    private func handleGlobalLeftMouseUp() {
        didHideOthersForCurrentMove = false
        let actions = syncController.handlePointerUp(
            activeAppLiveFrame: hasActiveNativeWindow ? currentObservedAppLiveFrame() : nil,
            hasActiveNativeWindow: hasActiveNativeWindow,
            now: nowTime
        )
        executeSyncActions(actions)
    }

    // MARK: - Single Hardware VSYNC Engine (60Hz/120Hz/144Hz CADisplayLink + 10µs CGSGetWindowBounds)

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
        guard hasAccessibilityPermission, !isWorkspaceHidden else { return }

        let liveFrame: CGRect?
        if hasActiveNativeWindow, let wid = observedWindowID {
            liveFrame = AccessibilityHelper.liveWindowCocoaFrame(windowID: wid)
        } else {
            liveFrame = nil
        }

        let actions = syncController.tickVSync(
            now: nowTime,
            activeAppLiveFrame: liveFrame,
            isActiveAppResizable: hasActiveNativeWindow && observedWindowResizable,
            hasActiveNativeWindow: hasActiveNativeWindow,
            isAXPusherIdle: axPusher.isIdle,
            isMouseDown: isPrimaryMouseButtonDown,
            isOwnWindowInLiveResize: isOwnWindowInLiveResize,
            currentMouseLocation: NSEvent.mouseLocation
        )
        if !actions.isEmpty {
            executeSyncActions(actions)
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
        guard case .idle = syncController.mode else { return }
        guard let app = selectedApp, !app.isDetached, let running = app.runningApplication() else { return }

        if let window = observedWindow, observedPID == running.processIdentifier {
            if AccessibilityHelper.windowCocoaFrame(window) == nil {
                cachedMainWindows.removeValue(forKey: running.processIdentifier)
                detachAXObserver()
                if let replacement = AccessibilityHelper.findMainWindow(for: running, cachedWindow: nil, preferredFrame: contentFrame) {
                    cachedMainWindows[running.processIdentifier] = AXElementBox(replacement)
                    attachAXObserver(for: running.processIdentifier, window: replacement)
                    syncController.noteObservedAppBaseline(currentObservedAppLiveFrame())
                } else {
                    syncController.resetToIdle(observedAppFrame: nil)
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

        if Date() < suppressExternalActivationUntil {
            if selectedApp?.bundleIdentifier == bundleID {
                sidebarController?.orderBesideActiveApp()
            } else if let current = selectedApp, let curRun = current.runningApplication(), !curRun.isHidden {
                curRun.activate(options: [])
                if let curWin = observedWindow {
                    AccessibilityHelper.raiseWindow(curWin)
                }
                sidebarController?.orderBesideActiveApp()
            }
            return
        }

        // User clicked a notification, Menu Bar item, Dock icon, or Cmd+Tab for this chat app!
        let isSwitchingToDifferentApp = (selectedAppID != managed.id)
        if isSwitchingToDifferentApp {
            selectionEpoch &+= 1
            preSyncGen.bump()
            launchPollTask?.cancel()
            launchPollTask = nil
            axPusher.cancelAll()
            shadowAxPusher.cancelAll()
            didHideOthersForCurrentMove = false
        }

        selectedAppID = managed.id
        SettingsStore.shared.settings.lastSelectedBundleID = managed.bundleIdentifier
        DockBadgeMonitor.shared.pollOnce()

        if isWorkspaceHidden {
            isWorkspaceHidden = false
            vsyncDisplayLink?.isPaused = false
            applyFramesToOwnWindows(updateSidebar: true, updateStage: true)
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
            attachAXObserver(for: pid, window: mainWin)

            if isSwitchingToDifferentApp {
                let preFrame = currentObservedAppLiveFrame()
                let needsSnap = preFrame.map { WindowSyncController.frameDelta($0, contentFrame) > 2.5 } ?? true
                if needsSnap {
                    // Snap synchronously (position-first, 1 IPC on same size) immediately — never skip while mouseDown
                    // from a Notification/MenuBar/Dock click is still held, and never leave baseline stale!
                    applyContentFrameSync(to: mainWin)
                }
                let actions = syncController.beginProgrammaticShellMove(
                    newWorkspaceFrame: nil,
                    preMoveAppFrame: preFrame,
                    isAppSwitch: true,
                    pushToActiveApp: true,
                    initialPush: false,
                    now: nowTime
                )
                executeSyncActions(actions)
            } else if case .idle = syncController.mode, syncController.lastObservedAppFrame == nil {
                syncController.noteObservedAppBaseline(currentObservedAppLiveFrame())
            }

            sidebarController?.orderBesideActiveApp()
        } else if isSwitchingToDifferentApp {
            // App is still unhiding / creating its AXWindow (e.g. Qt WeChat 4.x clicked from Menu Bar or Notification):
            // hold `.settlingShell` and snap immediately as soon as the window appears!
            let epoch = selectionEpoch
            executeSyncActions(syncController.beginPendingAppAttach(now: nowTime))
            sidebarController?.orderBesideActiveApp()
            launchPollTask?.cancel()
            launchPollTask = Task { [weak self] in
                await self?.snapAndActivateAfterUnhide(
                    app: managed,
                    running: running,
                    previousApp: nil,
                    preferredCachedWindow: cached,
                    preferredWID: cached.flatMap { AccessibilityHelper.cgWindowID(for: $0, pid: pid) },
                    epoch: epoch
                )
            }
        } else {
            sidebarController?.orderBesideActiveApp()
        }
    }

    private func handleAppTerminated(_ terminated: NSRunningApplication) {
        cachedMainWindows.removeValue(forKey: terminated.processIdentifier)
        if observedPID == terminated.processIdentifier {
            detachAXObserver()
            syncController.resetToIdle(observedAppFrame: nil)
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
                        self.syncController.resetToIdle(observedAppFrame: nil)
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
                    self.syncController.sidebarWidth = CGFloat(newSettings.sidebarWidth)
                    let actions = self.syncController.beginProgrammaticShellMove(
                        newWorkspaceFrame: self.workspaceFrame,
                        preMoveAppFrame: self.currentObservedAppLiveFrame(),
                        isAppSwitch: false,
                        pushToActiveApp: self.hasActiveNativeWindow,
                        initialPush: true,
                        now: self.nowTime
                    )
                    self.executeSyncActions(actions)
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
                        self.syncController.resetToIdle(observedAppFrame: nil)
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
                    syncController.resetToIdle(observedAppFrame: nil)
                    updateStageState(.detached(updated))
                }
                updated.runningApplication()?.unhide()
            } else if selectedAppID == updated.id {
                selectApp(updated, allowAutoLaunch: false)
            }
        }
    }
}
