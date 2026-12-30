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
        let isCrossDisplay: Bool
        let centerOnly: Bool
    }

    private let queue: DispatchQueue
    private let lock = NSLock()
    private var pending: Request?
    private var isScheduled = false
    private var isExecuting = false
    private var cancelEpoch: UInt64 = 0

    init(label: String = "com.chatdeck.axFramePusher") {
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

    func push(
        window: AXUIElement,
        cocoaRect: CGRect,
        setSize: Bool,
        fullSettle: Bool,
        isCrossDisplay: Bool = false,
        centerOnly: Bool = false
    ) {
        lock.lock()
        let epoch = cancelEpoch
        pending = Request(
            cancelEpoch: epoch,
            window: window,
            cocoaRect: cocoaRect,
            setSize: setSize,
            fullSettle: fullSettle,
            isCrossDisplay: isCrossDisplay,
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
                let curSize = (work.setSize && !work.isCrossDisplay) ? AccessibilityHelper.windowSize(work.window) : nil
                let plan = WindowFrameApplyPlan.plan(
                    currentSize: curSize,
                    targetSize: axRect.size,
                    setSize: work.setSize,
                    isCrossDisplay: work.isCrossDisplay
                )
                switch plan {
                case .positionOnly:
                    if !isCancelled(work.cancelEpoch) {
                        _ = AccessibilityHelper.setWindowPosition(work.window, axPoint: axRect.origin)
                    }
                case .positionThenSize:
                    if !isCancelled(work.cancelEpoch) {
                        _ = AccessibilityHelper.setWindowPosition(work.window, axPoint: axRect.origin)
                        if !isCancelled(work.cancelEpoch) {
                            _ = AccessibilityHelper.setWindowSize(work.window, size: axRect.size)
                        }
                    }
                case .sizePositionSize:
                    if !isCancelled(work.cancelEpoch) {
                        _ = AccessibilityHelper.setWindowSize(work.window, size: axRect.size)
                        if !isCancelled(work.cancelEpoch) {
                            _ = AccessibilityHelper.setWindowPosition(work.window, axPoint: axRect.origin)
                        }
                        if !isCancelled(work.cancelEpoch) {
                            _ = AccessibilityHelper.setWindowSize(work.window, size: axRect.size)
                        }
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
    @Published private(set) var installedBundleIDs: Set<String> = []
    @Published private(set) var hasAccessibilityPermission: Bool = AccessibilityHelper.isTrusted
    @Published private(set) var stageState: StageState = .hidden
    @Published private(set) var isMaximized: Bool = false
    @Published private(set) var isWorkspaceHidden: Bool = false
    /// Bundle IDs whose Accessibility API is restricted by macOS itself (e.g. Apple Messages `com.apple.MobileSMS`),
    /// handled automatically via instant pass-through focus switching without stalling on a loading card.
    @Published private(set) var axProtectedBundleIDs: Set<String> = []

    /// Checks actual visible auxiliary windows (Settings, AppPicker, MacToolsUpdater update sheet, or alerts)
    /// directly from AppKit so opening/closing multiple auxiliary windows can never desync a boolean flag.
    private var hasVisibleAuxiliaryWindow: Bool {
        let sidebarWin = sidebarController?.window
        let stageWin = stageController?.window
        return NSApp.windows.contains { win in
            guard win !== sidebarWin, win !== stageWin, win.isVisible else { return false }
            return win.level == .normal || win.isSheet
        }
    }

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

    /// Cached main window AXUIElement, WindowServer CGWindowID, and resizability per PID
    /// to avoid hijacking popups and enable single-IPC fast snaps when waking hidden Qt apps.
    private var cachedMainWindows: [pid_t: AXElementBox] = [:]
    private var cachedMainWindowIDs: [pid_t: CGWindowID] = [:]
    private var cachedMainWindowResizable: [pid_t: Bool] = [:]

    /// Active AXObserver watching the currently selected chat app.
    private var axObserver: AXObserver?
    private var observedPID: pid_t?
    private var observedWindow: AXUIElement?
    private var observedWindowID: CGWindowID?
    private var observedWindowResizable: Bool = true
    private var didHideOthersForCurrentMove = false
    private var readOnlyNeedsPersistAfterDrag = false

    private let axPusher = AXFramePusher()
    private let preSyncQueue = DispatchQueue(label: "com.chatdeck.preSyncHidden", qos: .userInteractive)
    private let preSyncGen = AtomicGeneration()
    private var selectionEpoch: Int = 0
    private var inFlightUnhides: Set<String> = []
    private var cancelledUnhides: [String: Date] = [:]
    /// Apps whose Accessibility window handle breaks (`-25202`) on `NSRunningApplication.hide()`
    /// (notably Qt 6 WeChat 4.x). Instead of `hide()` during drags, they are parked in a 1pt screen corner
    /// so their AX handle stays alive and can slide silently behind the active window once the drag settles.
    private let cornerParkBundles: Set<String> = ["com.tencent.xinWeChat"]
    private var lastAppliedSettingsSnapshot: AppSettings = SettingsStore.shared.settings

    /// Single hardware VSYNC displayLink (60Hz/120Hz/144Hz) running ~10µs `CGSGetWindowBounds`
    /// to drive `.settlingShell` convergence and silky `.followingApp` / `.idle` tracking.
    private var vsyncDisplayLink: CADisplayLink?
    private var pendingDisplayLinkRebind = false

    private var permissionTimer: Timer?
    private var trackingTimer: Timer?
    private var watchdogMissCount: Int = 0
    private var workspaceObservers: [NSObjectProtocol] = []
    private var screenParamObserver: NSObjectProtocol?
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

    private var hasActiveReadOnlyCGWindow: Bool {
        stageState == .hidden && observedWindow == nil && observedWindowID != nil && selectedApp?.isDetached != true
    }

    private var isChatDeckOrSelectedAppFrontmost: Bool {
        guard let frontBundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return false }
        let selfBundle = Bundle.main.bundleIdentifier ?? "com.chatdeck.app"
        if frontBundle == selfBundle { return true }
        if let activeBundle = selectedApp?.bundleIdentifier, frontBundle == activeBundle { return true }
        return false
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
        refreshInstalledApps()
        observeWorkspaceNotifications()
        observeScreenParameters()
        observeSettingsChanges()
        startPermissionWatcher()
        startIdleWatchdog()

        DockBadgeMonitor.shared.start()
        HotkeyManager.shared.onToggleWorkspace = { [weak self] in
            self?.toggleWorkspaceVisibility()
        }
        HotkeyManager.shared.onSelectAppAtIndex = { [weak self] index in
            self?.selectApp(at: index)
        }
        HotkeyManager.shared.start()

        // Position windows before showing & installing displayLink so CADisplayLink binds to the target display.
        applyFramesToOwnWindows(updateSidebar: true, updateStage: true)
        sidebarController?.showWindow(nil)
        installVSyncDisplayLink()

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
        launchPollTask?.cancel()
        axPusher.cancelAll()
        detachAXObserver()
        DockBadgeMonitor.shared.stop()
        HotkeyManager.shared.stop()

        let nc = NSWorkspace.shared.notificationCenter
        for token in workspaceObservers {
            nc.removeObserver(token)
        }
        workspaceObservers.removeAll()

        if let token = screenParamObserver {
            NotificationCenter.default.removeObserver(token)
            screenParamObserver = nil
        }
    }

    /// Ensures no chat app is stranded hidden or corner-parked when quitting ChatDeck,
    /// using a bounded wait so a stalled background app can never block quit indefinitely.
    func prepareForTermination() {
        preSyncGen.bump()
        stop()
        restoreCornerParkedAppsBoundedForTermination(to: contentFrame, timeout: 0.6)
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
            // Only pre-sync hidden apps once workspace is cleanly idle (never mid-drag or mid-settle)
            if case .idle = self.syncController.mode {
                let frontBundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
                let selfBundle = Bundle.main.bundleIdentifier ?? "com.chatdeck.app"
                if frontBundle == selfBundle || (frontBundle != nil && frontBundle == self.selectedApp?.bundleIdentifier) {
                    self.sidebarController?.orderBesideActiveApp(
                        relativeTo: self.observedWindowID,
                        activePID: self.observedPID,
                        onlyIfFrontmost: true
                    )
                }
                self.preSyncHiddenManagedApps(to: targetContent)
            }
        }
        saveFrameWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: item)
    }

    private func clearCachedWindow(for pid: pid_t) {
        cachedMainWindows.removeValue(forKey: pid)
        cachedMainWindowIDs.removeValue(forKey: pid)
        cachedMainWindowResizable.removeValue(forKey: pid)
    }

    private nonisolated static func resolveLiveMainWindow(
        for running: NSRunningApplication,
        cached: AXUIElement?,
        preferredFrame: CGRect?
    ) -> (window: AXUIElement, refreshed: Bool)? {
        if let cached, AccessibilityHelper.windowPosition(cached) != nil {
            return (cached, false)
        }
        guard let found = AccessibilityHelper.findMainWindow(
            for: running,
            cachedWindow: nil,
            preferredFrame: preferredFrame
        ) else {
            return nil
        }
        return (found, true)
    }

    /// Silently aligns inactive managed apps to `targetContent` once a drag/move settles:
    /// - Standard apps (`Telegram`, `QQ`, `WeCom`, `Doubao`, `Mail`): updated while `isHidden == true`.
    /// - Corner-parked Qt apps (`WeChat`): silently moved from the 1pt corner straight behind the opaque
    ///   active native chat window (with strict size-occlusion and WindowServer Z-order verification) so the
    ///   next click on WeChat raises it in-place with zero flash and zero delay.
    private func preSyncHiddenManagedApps(to targetContent: CGRect) {
        guard hasAccessibilityPermission else { return }
        let activeBundle = selectedApp?.bundleIdentifier
        var hiddenTargets: [(running: NSRunningApplication, cached: AXElementBox?)] = []
        var cornerParkTargets: [(running: NSRunningApplication, cached: AXElementBox?, wid: CGWindowID?)] = []

        for app in SettingsStore.shared.apps {
            guard app.bundleIdentifier != activeBundle, !app.isDetached else { continue }
            guard let running = app.runningApplication(), !running.isTerminated else { continue }
            let pid = running.processIdentifier

            if cornerParkBundles.contains(app.bundleIdentifier) {
                if !running.isHidden {
                    cornerParkTargets.append((running, cachedMainWindows[pid], cachedMainWindowIDs[pid]))
                }
                continue
            }

            if running.isHidden {
                hiddenTargets.append((running, cachedMainWindows[pid]))
            }
        }
        guard !hiddenTargets.isEmpty || !cornerParkTargets.isEmpty else { return }

        let canRestBehindActive = (stageState == .hidden && observedWindow != nil && observedWindowID != nil && selectedApp?.isDetached != true)
        let activeWindowBox = canRestBehindActive ? observedWindow.map(AXElementBox.init) : nil
        let activeWID = canRestBehindActive ? observedWindowID : nil
        let activePID = canRestBehindActive ? observedPID : nil
        let activeRunning = canRestBehindActive ? selectedApp?.runningApplication() : nil
        let screenFrames = NSScreen.screens.map(\.frame)

        let gen = preSyncGen.bump()
        let gate = preSyncGen
        preSyncQueue.async { [weak self] in
            // 1. Silently move corner-parked apps (Qt WeChat) directly behind the opaque active chat window.
            if let activeWindowBox, let activeWID {
                for entry in cornerParkTargets {
                    guard gate.current == gen else { return }
                    guard !entry.running.isHidden, !entry.running.isTerminated, !entry.running.isActive else { continue }
                    guard let activeLive = AccessibilityHelper.liveWindowCocoaFrame(windowID: activeWID),
                          WindowParkPlanner.canSafelyRestBehindActiveWindow(
                              parkedSize: targetContent.size,
                              activeWindowFrame: activeLive,
                              targetContentFrame: targetContent
                          ) else {
                        continue
                    }

                    let pid = entry.running.processIdentifier
                    guard let resolved = Self.resolveLiveMainWindow(
                        for: entry.running,
                        cached: entry.cached?.element,
                        preferredFrame: targetContent
                    ) else {
                        continue
                    }
                    let win = resolved.window
                    guard AccessibilityHelper.isWindowResizable(win) else { continue }

                    let wid = (resolved.refreshed ? nil : entry.wid) ?? AccessibilityHelper.cgWindowID(for: win, pid: pid)
                    if resolved.refreshed {
                        let box = AXElementBox(win)
                        Task { @MainActor [weak self] in
                            self?.cachedMainWindows[pid] = box
                            if let wid { self?.cachedMainWindowIDs[pid] = wid }
                            self?.cachedMainWindowResizable[pid] = true
                        }
                    }
                    let cur = wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                        ?? AccessibilityHelper.windowCocoaFrame(win)
                    if let cur, WindowSyncController.frameDelta(cur, targetContent) <= 1.5 {
                        continue
                    }

                    guard gate.current == gen, !entry.running.isHidden, !entry.running.isTerminated, !entry.running.isActive else { return }
                    AccessibilityHelper.setWindowCocoaFrame(win, cocoaRect: targetContent, setSize: true, isCrossDisplay: true)

                    usleep(25_000)
                    guard gate.current == gen, !entry.running.isHidden, !entry.running.isTerminated, !entry.running.isActive else { return }

                    var after = wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                        ?? AccessibilityHelper.windowCocoaFrame(win)
                    if let afterVal = after, WindowSyncController.frameDelta(afterVal, targetContent) > 2.0 {
                        AccessibilityHelper.setWindowCocoaFrame(win, cocoaRect: targetContent, setSize: true, isCrossDisplay: true)
                        usleep(25_000)
                        guard gate.current == gen, !entry.running.isHidden, !entry.running.isTerminated, !entry.running.isActive else { return }
                        after = wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                            ?? AccessibilityHelper.windowCocoaFrame(win)
                    }

                    // Safety Check 1: If the background app enforced a larger min-size that would peek out
                    // around the active chat window, return it to the 1pt corner until selected.
                    // Re-verify `!entry.running.isActive` so we NEVER park a window the user just activated!
                    if let after,
                       !entry.running.isActive,
                       let latestActive = AccessibilityHelper.liveWindowCocoaFrame(windowID: activeWID),
                       (after.width > latestActive.width + 2.0 || after.height > latestActive.height + 2.0),
                       let parkOrigin = WindowParkPlanner.parkOrigin(forWindowSize: after.size, screens: screenFrames) {
                        let parkRect = CGRect(origin: parkOrigin, size: after.size)
                        AccessibilityHelper.setWindowCocoaFrame(win, cocoaRect: parkRect, setSize: false, isCrossDisplay: false)
                        continue
                    }

                    // Safety Check 2: Verify the active chat window remains strictly in front in WindowServer Z-order,
                    // ONLY when the active chat app is STILL frontmost (never steal focus back if user switched away!).
                    if let wid,
                       gate.current == gen,
                       !entry.running.isActive,
                       activeRunning?.isActive == true,
                       let bgZ = AccessibilityHelper.windowZOrderIndex(windowID: wid),
                       let activeZ = AccessibilityHelper.windowZOrderIndex(windowID: activeWID),
                       bgZ < activeZ {
                        AccessibilityHelper.raiseWindow(activeWindowBox.element)
                        Task { @MainActor [weak self] in
                            self?.sidebarController?.orderBesideActiveApp(
                                relativeTo: activeWID,
                                activePID: activePID,
                                onlyIfFrontmost: true
                            )
                        }
                    }
                }
            }

            // 2. Silently align truly hidden apps (Telegram, QQ, WeCom, Doubao, Mail).
            for entry in hiddenTargets {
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
                AccessibilityHelper.setWindowCocoaFrame(win, cocoaRect: targetContent, setSize: true, isCrossDisplay: true)

                usleep(25_000)
                guard gate.current == gen else { return }
                if entry.running.isHidden, !entry.running.isTerminated {
                    let after = wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                        ?? AccessibilityHelper.windowCocoaFrame(win)
                    if let after, WindowSyncController.frameDelta(after, targetContent) > 2.0 {
                        AccessibilityHelper.setWindowCocoaFrame(win, cocoaRect: targetContent, setSize: true, isCrossDisplay: true)
                    }
                }
            }
        }
    }

    /// Asynchronously restores any corner-parked apps (Qt WeChat) on `preSyncQueue` without ever blocking
    /// the Main Thread, then runs `completion` on `@MainActor`.
    private func restoreCornerParkedAppsAsync(
        to targetContent: CGRect,
        onlyBundleID: String? = nil,
        completion: (@MainActor () -> Void)? = nil
    ) {
        guard hasAccessibilityPermission else {
            completion?()
            return
        }
        let gen = preSyncGen.bump()
        let targets = collectCornerParkRestoreCandidates(onlyBundleID: onlyBundleID)
        guard !targets.isEmpty else {
            completion?()
            return
        }
        let screenFrames = NSScreen.screens.map(\.frame)
        let gate = preSyncGen
        preSyncQueue.async { [weak self] in
            if gate.current == gen {
                Self.performCornerParkRestore(targets: targets, targetContent: targetContent, screenFrames: screenFrames)
            }
            if let completion {
                Task { @MainActor [weak self] in
                    _ = self
                    completion()
                }
            }
        }
    }

    /// Bounded synchronous corner-park restoration used strictly inside `prepareForTermination()`.
    private func restoreCornerParkedAppsBoundedForTermination(to targetContent: CGRect, timeout: TimeInterval) {
        guard hasAccessibilityPermission else { return }
        preSyncGen.bump()
        let targets = collectCornerParkRestoreCandidates(onlyBundleID: nil)
        guard !targets.isEmpty else { return }
        let screenFrames = NSScreen.screens.map(\.frame)
        let sem = DispatchSemaphore(value: 0)
        preSyncQueue.async {
            Self.performCornerParkRestore(targets: targets, targetContent: targetContent, screenFrames: screenFrames)
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + timeout)
    }

    private func collectCornerParkRestoreCandidates(
        onlyBundleID: String?
    ) -> [(running: NSRunningApplication, cached: AXElementBox?, wid: CGWindowID?)] {
        var targets: [(running: NSRunningApplication, cached: AXElementBox?, wid: CGWindowID?)] = []
        for app in SettingsStore.shared.apps {
            guard cornerParkBundles.contains(app.bundleIdentifier) else { continue }
            if let onlyBundleID, app.bundleIdentifier != onlyBundleID { continue }
            guard let running = app.runningApplication(), !running.isHidden, !running.isTerminated else { continue }
            let pid = running.processIdentifier
            targets.append((running, cachedMainWindows[pid], cachedMainWindowIDs[pid]))
        }
        return targets
    }

    private nonisolated static func performCornerParkRestore(
        targets: [(running: NSRunningApplication, cached: AXElementBox?, wid: CGWindowID?)],
        targetContent: CGRect,
        screenFrames: [CGRect]
    ) {
        for entry in targets {
            guard !entry.running.isHidden, !entry.running.isTerminated else { continue }
            let pid = entry.running.processIdentifier
            guard let resolved = Self.resolveLiveMainWindow(
                for: entry.running,
                cached: entry.cached?.element,
                preferredFrame: targetContent
            ) else {
                continue
            }
            let win = resolved.window
            let wid = (resolved.refreshed ? nil : entry.wid)
                ?? AccessibilityHelper.cgWindowID(for: win, pid: pid)
            let cur = wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                ?? AccessibilityHelper.windowCocoaFrame(win)
            if let cur, WindowParkPlanner.isWindowParked(cur, screens: screenFrames) {
                AccessibilityHelper.setWindowCocoaFrame(win, cocoaRect: targetContent, setSize: true, isCrossDisplay: true)
            }
        }
    }

    // MARK: - Sync Action Executor

    private func executeSyncActions(_ actions: [WindowSyncAction]) {
        for action in actions {
            switch action {
            case .cancelAppPushes:
                axPusher.cancelAll()

            case .hideStackedAppsIfNeeded:
                hideStackedAppsOnMoveIfNeeded()

            case .applyOwnWindows(_, let targetSidebar, let targetContent, let updateSidebar, let updateStage):
                applyFramesToOwnWindows(
                    sidebarTarget: targetSidebar,
                    contentTarget: targetContent,
                    updateSidebar: updateSidebar,
                    updateStage: updateStage
                )

            case .pushActiveApp(_, let targetContent, let setSize, let fullSettle):
                pushActiveAppFrame(targetContent, setSize: setSize, fullSettle: fullSettle)

            case .refreshActiveAppHandle:
                refreshObservedMainWindowHandle()

            case .schedulePersistWorkspace(let ws, let content):
                scheduleSaveWorkspaceFrame(workspace: ws, content: content)
            }
        }
        updateDisplayLinkPowerState()
    }

    /// Ultra-fast (~10µs) WindowServer-only frame read; safe inside 120Hz VSYNC (NEVER blocks on AX IPC).
    private func currentObservedAppFastWindowServerFrame() -> CGRect? {
        guard let wid = observedWindowID else { return nil }
        return AccessibilityHelper.liveWindowCocoaFrame(windowID: wid)
    }

    private func currentObservedAppLiveFrame() -> CGRect? {
        if let fast = currentObservedAppFastWindowServerFrame() {
            return fast
        }
        return observedWindow.flatMap { AccessibilityHelper.windowCocoaFrame($0) }
    }

    private func areFramesOnSameScreen(_ a: CGRect, _ b: CGRect) -> Bool {
        let screens = NSScreen.screens
        guard screens.count > 1 else { return true }

        func screenFor(_ rect: CGRect) -> NSScreen? {
            let center = CGPoint(x: rect.midX, y: rect.midY)
            if let direct = screens.first(where: { $0.frame.contains(center) }) {
                return direct
            }
            var bestScreen: NSScreen?
            var bestArea: CGFloat = 0
            for screen in screens {
                let inter = rect.intersection(screen.frame)
                if !inter.isNull && !inter.isEmpty {
                    let area = inter.width * inter.height
                    if area > bestArea {
                        bestArea = area
                        bestScreen = screen
                    }
                }
            }
            return bestScreen
        }

        guard let screenA = screenFor(a), let screenB = screenFor(b) else {
            // Conservatively treat off-screen / corner-parked frames as cross-display so
            // `sizePositionSize` guarantees reliable landing on the destination display.
            return false
        }
        return screenA == screenB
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
            let liveFrame = currentObservedAppFastWindowServerFrame()
            let crossDisplay = liveFrame.map { !areFramesOnSameScreen($0, targetContent) } ?? fullSettle
            axPusher.push(
                window: mainWin,
                cocoaRect: targetContent,
                setSize: fullSettle ? true : setSize,
                fullSettle: fullSettle,
                isCrossDisplay: crossDisplay,
                centerOnly: false
            )
        } else {
            axPusher.push(
                window: mainWin,
                cocoaRect: targetContent,
                setSize: false,
                fullSettle: false,
                isCrossDisplay: false,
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

        if hasActiveReadOnlyCGWindow,
           let wid = observedWindowID,
           let pid = observedPID,
           let liveFrame = AccessibilityHelper.liveWindowCocoaFrame(windowID: wid) {
            if isWorkspaceHidden {
                isWorkspaceHidden = false
                sidebarController?.showWindow(nil)
            }
            bindReadOnlyCGWindow(pid: pid, windowID: wid, liveFrame: liveFrame)
            return
        }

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
        if let activeBundle = selectedApp?.bundleIdentifier {
            hideOtherManagedApps(except: activeBundle)
        }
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
                if cornerParkBundles.contains(prev.bundleIdentifier) {
                    let pid = prevRunning.processIdentifier
                    parkAppsInCorner(
                        [(prevRunning, cachedMainWindows[pid], cachedMainWindowIDs[pid])],
                        fallbackSize: contentFrame.size,
                        screenFrames: NSScreen.screens.map(\.frame)
                    )
                } else {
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
            // Fast 15ms cadence for the first 40 polls (~600ms) so reopened windows snap right away,
            // then relax to 200ms while waiting on cold app launches.
            for poll in 0..<90 {
                if Task.isCancelled { return }
                guard let self, self.selectedAppID == app.id else { return }

                if let running = runningApp ?? app.runningApplication(), !running.isTerminated {
                    let pid = running.processIdentifier
                    if AccessibilityHelper.isTrusted && AccessibilityHelper.probeApplicationAXAccess(for: pid) == .apiDisabled {
                        self.launchPollTask = nil
                        self.attachSystemProtectedApp(app, running: running)
                        return
                    }
                    let cached = self.cachedMainWindows[pid]?.element
                    let expectedWID = self.cachedMainWindowIDs[pid]
                    if AccessibilityHelper.fastActiveMainWindow(
                        for: running,
                        expectedWindowID: expectedWID,
                        cachedWindow: cached,
                        preferredFrame: self.contentFrame
                    ) != nil {
                        self.attachAndFocusRunningApp(app, running: running, previousApp: previousApp)
                        return
                    }
                }
                let sleepNs: UInt64 = poll < 40 ? 15_000_000 : 200_000_000
                try? await Task.sleep(nanoseconds: sleepNs)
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

    private func startReadOnlyCGWindowPoll(pid: pid_t, epoch: Int) {
        launchPollTask?.cancel()
        launchPollTask = Task { [weak self] in
            for _ in 0..<120 {
                if Task.isCancelled { return }
                guard let self, self.selectionEpoch == epoch else { return }
                if let cg = AccessibilityHelper.findPrimaryOnScreenCGWindow(for: pid) {
                    self.launchPollTask = nil
                    self.bindReadOnlyCGWindow(pid: pid, windowID: cg.windowID, liveFrame: cg.cocoaFrame)
                    return
                }
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            if let self, self.selectionEpoch == epoch {
                self.launchPollTask = nil
            }
        }
    }

    private func attachSystemProtectedApp(_ app: ManagedApp, running: NSRunningApplication) {
        let epoch = selectionEpoch
        let pid = running.processIdentifier
        axProtectedBundleIDs.insert(app.bundleIdentifier)
        detachAXObserver()
        readOnlyNeedsPersistAfterDrag = false
        isMaximized = false
        preMaximizeFrame = nil
        syncController.resetToIdle(observedAppFrame: nil)
        updateStageState(.hidden)
        hideOtherManagedApps(except: app.bundleIdentifier)

        if running.isHidden {
            running.unhide()
        }

        if let cg = AccessibilityHelper.findPrimaryOnScreenCGWindow(for: pid) {
            bindReadOnlyCGWindow(pid: pid, windowID: cg.windowID, liveFrame: cg.cocoaFrame)
        } else {
            // Wait briefly for the protected app to finish cold-launching or unhiding its window,
            // then snap the sidebar right onto its exact left edge and height.
            startReadOnlyCGWindowPoll(pid: pid, epoch: epoch)
        }

        if let url = app.resolveAppURL() {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] _, _ in
                Task { @MainActor in
                    guard let self, self.selectionEpoch == epoch else { return }
                    if self.observedWindowID == nil,
                       let cg = AccessibilityHelper.findPrimaryOnScreenCGWindow(for: pid) {
                        self.bindReadOnlyCGWindow(pid: pid, windowID: cg.windowID, liveFrame: cg.cocoaFrame)
                    } else {
                        self.sidebarController?.orderBesideActiveApp(
                            relativeTo: self.observedWindowID,
                            activePID: pid,
                            onlyIfFrontmost: false
                        )
                    }
                }
            }
        } else {
            running.activate(options: [])
            sidebarController?.orderBesideActiveApp(relativeTo: observedWindowID, activePID: pid, onlyIfFrontmost: false)
        }
    }

    private func bindReadOnlyCGWindow(pid: pid_t, windowID: CGWindowID, liveFrame: CGRect) {
        launchPollTask?.cancel()
        launchPollTask = nil
        observedPID = pid
        observedWindow = nil
        observedWindowID = windowID
        observedWindowResizable = false
        cachedMainWindowIDs[pid] = windowID

        let changed = syncController.adoptReadOnlyAppFrame(liveFrame)
        applyFramesToOwnWindows(updateSidebar: true, updateStage: false)
        sidebarController?.orderBesideActiveApp(relativeTo: windowID, activePID: pid, onlyIfFrontmost: false)
        updateDisplayLinkPowerState()
        if changed {
            scheduleSaveWorkspaceFrame()
        }
    }

    private func attachAndFocusRunningApp(_ app: ManagedApp, running: NSRunningApplication, previousApp: ManagedApp?) {
        let epoch = selectionEpoch
        suppressExternalActivationUntil = Date().addingTimeInterval(0.65)
        executeSyncActions(syncController.beginPendingAppAttach(now: nowTime))

        let wasHidden = running.isHidden
        let pid = running.processIdentifier
        let cached = cachedMainWindows[pid]?.element

        // Detect OS-protected apps (e.g. Apple Messages / `com.apple.MobileSMS` on macOS 26/27) where
        // macOS itself returns `kAXErrorAPIDisabled` despite `AXIsProcessTrusted() == true`.
        // Switch via instant pass-through activation instead of hanging on the "Opening..." loading screen.
        if AccessibilityHelper.isTrusted && AccessibilityHelper.probeApplicationAXAccess(for: pid) == .apiDisabled {
            attachSystemProtectedApp(app, running: running)
            return
        }

        if wasHidden {
            let skipPreHiddenMove = cornerParkBundles.contains(app.bundleIdentifier)

            if !skipPreHiddenMove,
               let preWin = AccessibilityHelper.findMainWindow(for: running, cachedWindow: cached, preferredFrame: contentFrame) {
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

                // Move while STILL hidden, wait briefly for WindowServer commit, THEN unhide & raise!
                applyContentFrameSync(to: preWin)
                launchPollTask?.cancel()
                launchPollTask = Task { [weak self] in
                    guard let self else { return }
                    var movedWhileHidden = false
                    for _ in 0..<8 {
                        try? await Task.sleep(nanoseconds: 5_000_000)
                        if Task.isCancelled || self.selectionEpoch != epoch { return }
                        let nowFr = wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                            ?? AccessibilityHelper.windowCocoaFrame(preWin)
                        if let nowFr, WindowSyncController.frameDelta(nowFr, self.contentFrame) <= 2.5 {
                            movedWhileHidden = true
                            break
                        }
                    }

                    guard !Task.isCancelled, self.selectionEpoch == epoch else { return }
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

                    await self.snapAndActivateAfterUnhide(
                        app: app,
                        running: running,
                        previousApp: previousApp,
                        epoch: epoch
                    )
                }
                return
            }

            // Cold-hidden Qt app (e.g. user pressed Cmd+H or woke from hideWorkspace):
            // On macOS 14+, cooperative `running.activate(options: [])` from a non-activating sidebar is dropped
            // AND Qt WeChat orders out its window on `hide()`, requiring a LaunchServices reopen (`openApplication`)
            // to restore its AXWindow. Fire `openApplication` immediately + watch at 2ms (no 500ms timeout!).
            inFlightUnhides.insert(app.bundleIdentifier)
            running.unhide()
            if let url = app.resolveAppURL() {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in }
            } else {
                running.activate(options: [])
            }
            launchPollTask?.cancel()
            launchPollTask = Task { [weak self] in
                await self?.snapAndActivateAfterUnhide(
                    app: app,
                    running: running,
                    previousApp: previousApp,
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
        epoch: Int
    ) async {
        let pid = running.processIdentifier
        let expectedWID = cachedMainWindowIDs[pid]

        // Tight 2ms single-IPC watch so Qt WeChat's newly mapped window is moved off its stale
        // pre-hide position on the very first millisecond its AXUIElement becomes available.
        for poll in 0..<180 {
            if Task.isCancelled || selectionEpoch != epoch { return }
            let c = cachedMainWindows[pid]?.element
            if let match = AccessibilityHelper.fastActiveMainWindow(
                for: running,
                expectedWindowID: expectedWID,
                cachedWindow: c,
                preferredFrame: contentFrame
            ) {
                let found = match.window
                let wid = match.windowID
                cachedMainWindows[pid] = AXElementBox(found)
                if let wid { cachedMainWindowIDs[pid] = wid }

                let preFrame = wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                    ?? AccessibilityHelper.windowCocoaFrame(found)
                let resizable: Bool
                if let wid, wid == expectedWID, let cachedRes = cachedMainWindowResizable[pid] {
                    resizable = cachedRes
                } else {
                    resizable = AccessibilityHelper.isWindowResizable(found)
                    cachedMainWindowResizable[pid] = resizable
                }

                var didAlign = false
                if resizable {
                    if let preFrame, WindowSyncController.frameDelta(preFrame, contentFrame) <= 2.5 {
                        didAlign = true
                    } else {
                        let crossDisplay = preFrame.map { !areFramesOnSameScreen($0, contentFrame) } ?? true
                        AccessibilityHelper.fastPositionFirstSnap(
                            found,
                            cocoaRect: contentFrame,
                            curCocoaFrame: preFrame,
                            isCrossDisplay: crossDisplay
                        )

                        // Watch via 10µs CGSGetWindowBounds every 2ms; if Qt ignored IPC #1 mid-unhide,
                        // retry at 12ms (~1 frame), 28ms, 52ms, and 84ms instead of waiting 48ms.
                        for step in 1...60 {
                            try? await Task.sleep(nanoseconds: 2_000_000)
                            if Task.isCancelled || selectionEpoch != epoch { return }
                            let nowFr = wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                                ?? AccessibilityHelper.windowCocoaFrame(found)
                            if let nowFr, WindowSyncController.frameDelta(nowFr, contentFrame) <= 2.5 {
                                didAlign = true
                                break
                            }
                            if step == 6 || step == 14 || step == 26 || step == 42 {
                                let retryCross = nowFr.map { !areFramesOnSameScreen($0, contentFrame) } ?? true
                                AccessibilityHelper.setWindowCocoaFrame(
                                    found,
                                    cocoaRect: contentFrame,
                                    setSize: true,
                                    isCrossDisplay: retryCross
                                )
                            }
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
            if poll < 179 {
                try? await Task.sleep(nanoseconds: 2_000_000)
            }
        }
        if !Task.isCancelled && selectionEpoch == epoch {
            inFlightUnhides.remove(app.bundleIdentifier)
            launchPollTask = nil
            reopenOrShowNoWindow(app: app, running: running, previousApp: previousApp, epoch: epoch)
        }
    }

    private func reopenOrShowNoWindow(app: ManagedApp, running: NSRunningApplication, previousApp: ManagedApp?, epoch: Int) {
        if let url = app.resolveAppURL() {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            // Delay showing the Stage loading placeholder briefly so fast window reopens don't flash.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
                guard let self, self.selectionEpoch == epoch, self.stageState == .hidden else {
                    return
                }
                if case .settlingShell(let s) = self.syncController.mode, s.awaitingWindowAttach {
                    self.updateStageState(.launching(app))
                }
            }
            // Start watching immediately at 15ms cadence rather than waiting for openApplication completion.
            self.waitForMainWindowAndAttach(app: app, runningApp: running, previousApp: previousApp)
            NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] _, _ in
                Task { @MainActor in
                    guard let self else { return }
                    // Only restore the newer selectedApp if the stale reopen actually stole frontmost focus;
                    // never yank focus away if the user is typing in WeChat or another unrelated application.
                    if self.selectionEpoch != epoch,
                       running.isActive,
                       let current = self.selectedApp,
                       current.bundleIdentifier != app.bundleIdentifier,
                       let curRun = current.runningApplication(),
                       !curRun.isHidden {
                        if !curRun.isActive {
                            curRun.activate(options: [])
                            if let curWin = self.observedWindow {
                                AccessibilityHelper.raiseWindow(curWin)
                            }
                        }
                        self.sidebarController?.orderBesideActiveApp(relativeTo: self.observedWindowID, activePID: self.observedPID)
                    }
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
            // Snap BEHIND current front window first (e.g. moving corner-parked WeChat straight into contentFrame),
            // wait briefly for WindowServer commit, THEN raise!
            applyContentFrameSync(to: mainWin)
            launchPollTask?.cancel()
            launchPollTask = Task { [weak self] in
                guard let self else { return }
                for step in 1...12 {
                    try? await Task.sleep(nanoseconds: 6_000_000)
                    if Task.isCancelled || self.selectionEpoch != epoch { return }
                    let nowFr = wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                        ?? AccessibilityHelper.windowCocoaFrame(mainWin)
                    if let nowFr, WindowSyncController.frameDelta(nowFr, self.contentFrame) <= 2.5 {
                        break
                    }
                    if step == 6 {
                        self.applyContentFrameSync(to: mainWin)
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
        attachAXObserver(for: pid, window: mainWin)

        let alreadyActiveAndFront = running.isActive
            && (observedWindowID.map { AccessibilityHelper.isWindowFrontmostLayerZero(windowID: $0, ownerPID: pid) } ?? false)
        if !running.isActive {
            running.activate(options: [])
        }
        if !alreadyActiveAndFront {
            AccessibilityHelper.raiseWindow(mainWin)
        }

        if stageState != .hidden {
            updateStageState(.hidden)
        }

        sidebarController?.orderBesideActiveApp(relativeTo: observedWindowID, activePID: pid)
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
            let cur = AccessibilityHelper.windowCocoaFrame(window)
            let crossDisplay = cur.map { !areFramesOnSameScreen($0, contentFrame) } ?? true
            AccessibilityHelper.setWindowCocoaFrame(window, cocoaRect: contentFrame, setSize: true, isCrossDisplay: crossDisplay)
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

    private func hideOtherManagedApps(except activeBundleID: String) {
        guard SettingsStore.shared.settings.hideInactiveManagedApps else { return }
        let screenFrames = NSScreen.screens.map(\.frame)
        let defaultSize = contentFrame.size
        var toPark: [(running: NSRunningApplication, cached: AXElementBox?, wid: CGWindowID?)] = []

        for app in SettingsStore.shared.apps {
            guard app.bundleIdentifier != activeBundleID, !app.isDetached else { continue }
            guard let running = app.runningApplication(), !running.isHidden else { continue }
            if cornerParkBundles.contains(app.bundleIdentifier) {
                let pid = running.processIdentifier
                toPark.append((running, cachedMainWindows[pid], cachedMainWindowIDs[pid]))
            } else {
                running.hide()
            }
        }

        if !toPark.isEmpty {
            parkAppsInCorner(toPark, fallbackSize: defaultSize, screenFrames: screenFrames)
        }
    }

    private func hideAllManagedApps() {
        let hideEpoch = selectionEpoch
        preSyncGen.bump()
        let nonCornerApps = SettingsStore.shared.apps.filter { !$0.isDetached && !cornerParkBundles.contains($0.bundleIdentifier) }
        for app in nonCornerApps {
            if let running = app.runningApplication(), !running.isHidden {
                running.hide()
            }
        }
        restoreCornerParkedAppsAsync(to: contentFrame) { [weak self] in
            guard let self, self.selectionEpoch == hideEpoch,
                  self.isWorkspaceHidden || (self.sidebarController?.window?.isMiniaturized == true) else {
                return
            }
            for app in SettingsStore.shared.apps where !app.isDetached && self.cornerParkBundles.contains(app.bundleIdentifier) {
                if let running = app.runningApplication(), !running.isHidden {
                    running.hide()
                }
            }
        }
    }

    private func hideStackedAppsOnMoveIfNeeded() {
        guard !didHideOthersForCurrentMove else { return }
        didHideOthersForCurrentMove = true
        preSyncGen.bump()
        guard SettingsStore.shared.settings.hideInactiveManagedApps else { return }
        suppressExternalActivationUntil = Date().addingTimeInterval(0.40)

        let activeBundle = selectedApp?.bundleIdentifier
        var toHide: [NSRunningApplication] = []
        var toPark: [(running: NSRunningApplication, cached: AXElementBox?, wid: CGWindowID?)] = []

        for app in SettingsStore.shared.apps {
            guard app.bundleIdentifier != activeBundle && !app.isDetached else { continue }
            guard let running = app.runningApplication(), !running.isHidden else { continue }
            if cornerParkBundles.contains(app.bundleIdentifier) {
                let pid = running.processIdentifier
                toPark.append((running, cachedMainWindows[pid], cachedMainWindowIDs[pid]))
            } else {
                toHide.append(running)
            }
        }

        if !toPark.isEmpty {
            parkAppsInCorner(toPark, fallbackSize: contentFrame.size, screenFrames: NSScreen.screens.map(\.frame))
        }
        if !toHide.isEmpty {
            DispatchQueue.global(qos: .userInteractive).async {
                for running in toHide {
                    running.hide()
                }
            }
        }
    }

    /// Parks Qt apps (WeChat) in a 1pt screen corner on the serial `preSyncQueue` during active drags so
    /// they vanish immediately without peeking out behind the dragged window, while keeping their AX handle alive.
    private func parkAppsInCorner(
        _ targets: [(running: NSRunningApplication, cached: AXElementBox?, wid: CGWindowID?)],
        fallbackSize: CGSize,
        screenFrames: [CGRect]
    ) {
        let gen = preSyncGen.bump()
        let gate = preSyncGen
        preSyncQueue.async { [weak self] in
            for entry in targets {
                guard gate.current == gen else { return }
                guard !entry.running.isHidden, !entry.running.isTerminated, !entry.running.isActive else { continue }
                let pid = entry.running.processIdentifier
                guard let resolved = Self.resolveLiveMainWindow(
                    for: entry.running,
                    cached: entry.cached?.element,
                    preferredFrame: nil
                ) else {
                    continue
                }
                let win = resolved.window
                let wid = (resolved.refreshed ? nil : entry.wid) ?? AccessibilityHelper.cgWindowID(for: win, pid: pid)
                if resolved.refreshed {
                    let box = AXElementBox(win)
                    Task { @MainActor [weak self] in
                        self?.cachedMainWindows[pid] = box
                        if let wid { self?.cachedMainWindowIDs[pid] = wid }
                    }
                }
                let cur = wid.flatMap { AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }
                    ?? AccessibilityHelper.windowCocoaFrame(win)
                if let cur, WindowParkPlanner.isWindowParked(cur, screens: screenFrames) {
                    continue
                }
                let winSize = cur?.size ?? fallbackSize
                guard let parkOrigin = WindowParkPlanner.parkOrigin(forWindowSize: winSize, screens: screenFrames) else {
                    continue
                }
                let parkRect = CGRect(origin: parkOrigin, size: winSize)
                let sameScreen = WindowParkPlanner.isParkOnSameScreen(
                    currentFrame: cur,
                    parkOrigin: parkOrigin,
                    windowSize: winSize,
                    screens: screenFrames
                )
                if sameScreen {
                    let axPt = AccessibilityHelper.cocoaToAX(parkRect).origin
                    _ = AccessibilityHelper.setWindowPosition(win, axPoint: axPt)
                } else {
                    AccessibilityHelper.fastPositionFirstSnap(
                        win,
                        cocoaRect: parkRect,
                        curCocoaFrame: cur,
                        isCrossDisplay: true
                    )
                }

                usleep(20_000)
                guard gate.current == gen,
                      !entry.running.isHidden,
                      !entry.running.isTerminated,
                      !entry.running.isActive else { return }
                if let after = wid.flatMap({ AccessibilityHelper.liveWindowCocoaFrame(windowID: $0) }),
                   !WindowParkPlanner.isWindowParked(after, screens: screenFrames) {
                    AccessibilityHelper.setWindowCocoaFrame(win, cocoaRect: parkRect, setSize: true, isCrossDisplay: true)
                }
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

        if hasActiveReadOnlyCGWindow || axProtectedBundleIDs.contains(app.bundleIdentifier) {
            let pid = running.processIdentifier
            if let cg = AccessibilityHelper.findPrimaryOnScreenCGWindow(for: pid) {
                bindReadOnlyCGWindow(pid: pid, windowID: cg.windowID, liveFrame: cg.cocoaFrame)
            } else {
                attachSystemProtectedApp(app, running: running)
            }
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

        if !running.isActive {
            running.activate(options: [])
        }
        AccessibilityHelper.raiseWindow(mainWin)
        sidebarController?.orderBesideActiveApp(relativeTo: observedWindowID, activePID: running.processIdentifier)
    }

    /// Toggles maximize-to-visible-screen (green traffic light), avoiding macOS native fullscreen space isolation.
    func toggleMaximize() {
        preSyncGen.bump()
        // OS-protected apps (e.g. Apple Messages) cannot be resized via Accessibility; keep sidebar aligned
        // instead of toggling `isMaximized` into a state that fights the 120Hz reverse-lock.
        if hasActiveReadOnlyCGWindow,
           let wid = observedWindowID,
           let pid = observedPID,
           let liveFrame = AccessibilityHelper.liveWindowCocoaFrame(windowID: wid) {
            isMaximized = false
            preMaximizeFrame = nil
            bindReadOnlyCGWindow(pid: pid, windowID: wid, liveFrame: liveFrame)
            return
        }
        guard let screen = screenForWorkspace() else { return }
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
            hideOtherManagedApps(except: activeBundle)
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
        // Defer rebinding off the current run-loop turn so we NEVER invalidate CADisplayLink re-entrantly
        // inside its own vsyncTick -> fastUpdateFrame -> windowDidChangeScreen stack!
        guard !pendingDisplayLinkRebind else { return }
        pendingDisplayLinkRebind = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingDisplayLinkRebind = false
            self.installVSyncDisplayLink()
            self.updateDisplayLinkPowerState()
        }
    }

    /// Red traffic light / Global Hotkey when visible: hides the entire workspace cleanly without quitting chat apps.
    func hideWorkspace() {
        isWorkspaceHidden = true
        selectionEpoch &+= 1
        preSyncGen.bump()
        launchPollTask?.cancel()
        launchPollTask = nil
        axPusher.cancelAll()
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
        updateDisplayLinkPowerState()
        guard !hasVisibleAuxiliaryWindow else { return }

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
            if !running.isActive {
                running.activate(options: [])
                if let win = observedWindow {
                    AccessibilityHelper.raiseWindow(win)
                }
            }
            sidebarController?.orderBesideActiveApp(relativeTo: observedWindowID, activePID: observedPID)
            return
        }

        showWorkspace()
    }

    // MARK: - Bidirectional Sync Callbacks (Sidebar / Stage)

    func handleOwnWindowPointerDown(isStage: Bool) {
        didHideOthersForCurrentMove = false
        let actions = syncController.beginOwnWindowInteraction(
            isLiveResize: false,
            isStageWindow: isStage,
            currentAppFrame: currentObservedAppFastWindowServerFrame(),
            now: nowTime
        )
        executeSyncActions(actions)
        updateDisplayLinkPowerState()
    }

    func handleOwnWindowPointerUp(isStage: Bool) {
        didHideOthersForCurrentMove = false
        if !isStage && hasActiveReadOnlyCGWindow,
           let wid = observedWindowID,
           let liveFrame = AccessibilityHelper.liveWindowCocoaFrame(windowID: wid) {
            // Re-glue sidebar to the OS-protected window (since macOS blocks moving it via AX).
            _ = syncController.adoptReadOnlyAppFrame(liveFrame)
            applyFramesToOwnWindows(updateSidebar: true, updateStage: false)
            updateDisplayLinkPowerState()
            return
        }
        let actions = syncController.endOwnWindowInteraction(
            hasActiveNativeWindow: isStage ? false : hasActiveNativeWindow,
            now: nowTime
        )
        executeSyncActions(actions)
    }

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
            isInLiveResize: isOwnWindowInLiveResize,
            currentAppFrame: currentObservedAppFastWindowServerFrame(),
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
            syncController.noteProgrammaticOwnWindowFrames(
                sidebarActual: nil,
                stageActual: actualStage
            )
            stageController?.orderBesideSidebar()
        }
        updateDisplayLinkPowerState()
    }

    private func screenForWorkspace() -> NSScreen? {
        let center = CGPoint(x: workspaceFrame.midX, y: workspaceFrame.midY)
        return NSScreen.screens.first(where: { $0.frame.contains(center) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    // MARK: - AXObserver (Tracks Active App Move / Resize / Close)

    private func attachAXObserver(for pid: pid_t, window: AXUIElement) {
        if observedPID == pid, let existing = observedWindow, CFEqual(existing, window) {
            if observedWindowID == nil {
                observedWindowID = AccessibilityHelper.cgWindowID(for: window, pid: pid)
            }
            if let wid = observedWindowID {
                cachedMainWindowIDs[pid] = wid
            }
            // Only upgrade resizability from false -> true for an already-observed main window;
            // never downgrade true -> false on a transient Qt AX error while typing.
            if !observedWindowResizable, AccessibilityHelper.isWindowResizable(window) {
                observedWindowResizable = true
                cachedMainWindowResizable[pid] = true
            }
            return
        }
        detachAXObserver()

        var observer: AXObserver?
        let callback: AXObserverCallback = { _, element, notification, _ in
            let notifName = notification as String
            let box = AXElementBox(element)
            DispatchQueue.main.async {
                WindowOrchestrator.shared.handleAXNotification(notifName, element: box)
            }
        }

        let err = AXObserverCreate(pid, callback, &observer)
        guard err == .success, let observer else { return }

        let appElement = AccessibilityHelper.makeApplicationElement(pid: pid)
        AccessibilityHelper.applyMessagingTimeout(window)
        AXObserverAddNotification(observer, window, kAXMovedNotification as CFString, nil)
        AXObserverAddNotification(observer, window, kAXResizedNotification as CFString, nil)
        AXObserverAddNotification(observer, window, kAXUIElementDestroyedNotification as CFString, nil)
        AXObserverAddNotification(observer, window, kAXWindowMiniaturizedNotification as CFString, nil)
        AXObserverAddNotification(observer, appElement, kAXWindowCreatedNotification as CFString, nil)

        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        self.axObserver = observer
        self.observedPID = pid
        self.observedWindow = window
        let wid = AccessibilityHelper.cgWindowID(for: window, pid: pid)
        self.observedWindowID = wid
        if let wid { self.cachedMainWindowIDs[pid] = wid }
        let resizable = AccessibilityHelper.isWindowResizable(window)
        self.observedWindowResizable = resizable
        self.cachedMainWindowResizable[pid] = resizable
        self.watchdogMissCount = 0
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
        watchdogMissCount = 0
    }

    private func handleAXNotification(_ notification: String, element: AXElementBox) {
        guard hasAccessibilityPermission, !isWorkspaceHidden else { return }

        switch notification {
        case kAXMovedNotification, kAXResizedNotification:
            guard let observed = observedWindow, CFEqual(observed, element.element) else { return }
            let liveFrame = currentObservedAppLiveFrame()
            let actions = syncController.handleAXExternalAppMoved(
                liveFrame: liveFrame,
                isActiveAppResizable: observedWindowResizable,
                isMouseDown: isPrimaryMouseButtonDown,
                isOwnWindowInLiveResize: isOwnWindowInLiveResize,
                now: nowTime
            )
            executeSyncActions(actions)

        case kAXUIElementDestroyedNotification:
            // Ignore child-widget / popup / tooltip destruction events emitted by Qt 6 / Electron.
            guard let observed = observedWindow, CFEqual(observed, element.element) else { return }
            if let wid = observedWindowID, AccessibilityHelper.isWindowOnScreen(windowID: wid) {
                return
            }
            if let pid = observedPID {
                clearCachedWindow(for: pid)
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
            guard let observed = observedWindow, CFEqual(observed, element.element) else { return }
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
                        // Never re-activate / AXRaise if this is already the exact same observed main window
                        // (avoids stealing Qt WeChat input focus when emoji/mention/tooltip popups open).
                        if let existing = observedWindow, stageState == .hidden, CFEqual(existing, newMain) {
                            observedWindowResizable = true
                            cachedMainWindowResizable[running.processIdentifier] = true
                            return
                        }
                        cachedMainWindows[running.processIdentifier] = AXElementBox(newMain)
                        // Only steal/snap focus if this app or ChatDeck is currently frontmost;
                        // never interrupt typing in another application when a background chat window spawns.
                        if running.isActive || NSApp.isActive {
                            attachAndFocusRunningApp(app, running: running, previousApp: nil)
                        } else {
                            attachAXObserver(for: running.processIdentifier, window: newMain)
                        }
                    }
                }
            }

        default:
            break
        }
    }

    // MARK: - Single Hardware VSYNC Engine (60Hz/120Hz/144Hz CADisplayLink + 10µs CGSGetWindowBounds)

    private func installVSyncDisplayLink() {
        removeVSyncDisplayLink()
        guard let window = sidebarController?.window else { return }
        let link = window.displayLink(target: self, selector: #selector(vsyncTick(_:)))
        link.add(to: .main, forMode: .common)
        vsyncDisplayLink = link
        updateDisplayLinkPowerState()
    }

    private func removeVSyncDisplayLink() {
        vsyncDisplayLink?.invalidate()
        vsyncDisplayLink = nil
    }

    /// Pauses the 120Hz hardware VSYNC displayLink when ChatDeck is idle and backgrounded (0.0% idle CPU/battery),
    /// and instantly wakes it whenever ChatDeck or the active chat app is frontmost, dragging, or settling.
    private func updateDisplayLinkPowerState() {
        guard let link = vsyncDisplayLink else { return }
        if isWorkspaceHidden || (sidebarController?.window?.isMiniaturized == true) {
            if !link.isPaused { link.isPaused = true }
            return
        }

        let needsContinuousTick: Bool
        switch syncController.mode {
        case .draggingShell, .settlingShell, .followingApp:
            needsContinuousTick = true
        case .idle:
            let hasLiveTarget = hasActiveNativeWindow || hasActiveReadOnlyCGWindow
            needsContinuousTick = syncController.hasPendingIdlePersist
                || readOnlyNeedsPersistAfterDrag
                || (hasLiveTarget && (isChatDeckOrSelectedAppFrontmost || isPrimaryMouseButtonDown))
        }

        if link.isPaused == needsContinuousTick {
            link.isPaused = !needsContinuousTick
        }
    }

    @objc private func vsyncTick(_ link: CADisplayLink) {
        guard !isWorkspaceHidden else {
            link.isPaused = true
            return
        }

        // 120Hz reverse-lock for OS-protected apps (e.g. Apple Messages) where macOS blocks AX writes
        // but public CoreGraphics `CGSGetWindowBounds` provides exact real-time window geometry:
        // dragging or resizing Messages smoothly glides & resizes ChatDeck's Liquid Glass sidebar with it!
        if hasActiveReadOnlyCGWindow, let wid = observedWindowID {
            // Do not fight the user's own sidebar drag or resize; `handleOwnWindowPointerUp` re-glues on release.
            if !isOwnWindowInLiveResize && !syncController.isPointerDownInOwnWindow,
               let liveFrame = AccessibilityHelper.liveWindowCocoaFrame(windowID: wid) {
                let moved = syncController.adoptReadOnlyAppFrame(liveFrame)
                if moved {
                    applyFramesToOwnWindows(updateSidebar: true, updateStage: false)
                    if isPrimaryMouseButtonDown {
                        readOnlyNeedsPersistAfterDrag = true
                    } else {
                        scheduleSaveWorkspaceFrame()
                    }
                } else if readOnlyNeedsPersistAfterDrag && !isPrimaryMouseButtonDown {
                    readOnlyNeedsPersistAfterDrag = false
                    scheduleSaveWorkspaceFrame()
                }
            }
            updateDisplayLinkPowerState()
            return
        }

        let liveFrame: CGRect?
        if hasAccessibilityPermission, hasActiveNativeWindow, let wid = observedWindowID {
            liveFrame = AccessibilityHelper.liveWindowCocoaFrame(windowID: wid)
        } else {
            liveFrame = nil
        }

        let onTargetDisplay: Bool
        if let liveFrame {
            onTargetDisplay = areFramesOnSameScreen(liveFrame, contentFrame)
        } else {
            onTargetDisplay = true
        }

        let actions = syncController.tickVSync(
            now: nowTime,
            activeAppLiveFrame: liveFrame,
            isActiveAppResizable: hasAccessibilityPermission && hasActiveNativeWindow && observedWindowResizable,
            hasActiveNativeWindow: hasAccessibilityPermission && hasActiveNativeWindow,
            isAXPusherIdle: axPusher.isIdle,
            isMouseDown: isPrimaryMouseButtonDown,
            isOwnWindowInLiveResize: isOwnWindowInLiveResize,
            currentMouseLocation: NSEvent.mouseLocation,
            isActiveAppOnTargetDisplay: onTargetDisplay
        )
        if !actions.isEmpty {
            executeSyncActions(actions)
        } else {
            updateDisplayLinkPowerState()
        }
    }

    // MARK: - Lightweight Idle Watchdog (Detects Window Close / Reopen)

    private func startIdleWatchdog() {
        trackingTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.idleWatchdogTick()
            }
        }
        timer.tolerance = 0.15
        trackingTimer = timer
    }

    private func idleWatchdogTick() {
        guard hasAccessibilityPermission, !isWorkspaceHidden else { return }
        guard launchPollTask == nil else { return }
        guard case .idle = syncController.mode else { return }
        guard let app = selectedApp, !app.isDetached, let running = app.runningApplication() else { return }

        if hasActiveReadOnlyCGWindow, let wid = observedWindowID, observedPID == running.processIdentifier {
            if AccessibilityHelper.isWindowOnScreen(windowID: wid) {
                watchdogMissCount = 0
                return
            }
            if let replacement = AccessibilityHelper.findPrimaryOnScreenCGWindow(for: running.processIdentifier) {
                watchdogMissCount = 0
                bindReadOnlyCGWindow(pid: running.processIdentifier, windowID: replacement.windowID, liveFrame: replacement.cocoaFrame)
                return
            }
            watchdogMissCount += 1
            guard watchdogMissCount >= 2 else { return }
            watchdogMissCount = 0
            observedWindowID = nil
            observedPID = nil
            syncController.resetToIdle(observedAppFrame: nil)
            updateStageState(.noWindow(app))
            return
        }

        if let window = observedWindow, observedPID == running.processIdentifier {
            // Fast single-window WindowServer on-screen check first (~10µs, zero cross-process AX IPC):
            // avoids hitting Qt 6 WeChat's Accessibility thread every 0.45s while typing and prevents
            // transient AX stalls during IME/emoji popups from flashing StageWindow over WeChat!
            if let wid = observedWindowID, AccessibilityHelper.isWindowOnScreen(windowID: wid) {
                watchdogMissCount = 0
                return
            }

            if AccessibilityHelper.windowCocoaFrame(window) != nil {
                watchdogMissCount = 0
                return
            }

            watchdogMissCount += 1
            guard watchdogMissCount >= 2 else { return }
            watchdogMissCount = 0

            clearCachedWindow(for: running.processIdentifier)
            detachAXObserver()
            if let replacement = AccessibilityHelper.findMainWindow(for: running, cachedWindow: nil, preferredFrame: contentFrame) {
                cachedMainWindows[running.processIdentifier] = AXElementBox(replacement)
                attachAXObserver(for: running.processIdentifier, window: replacement)
                syncController.noteObservedAppBaseline(currentObservedAppLiveFrame())
            } else {
                syncController.resetToIdle(observedAppFrame: nil)
                updateStageState(.noWindow(app))
            }
        } else if observedWindow == nil, stageState != .hidden && stageState != .needsAccessibility {
            // Only auto-attach if the target chat app itself or ChatDeck is frontmost;
            // never steal focus while the user is typing in WeChat or another app.
            guard running.isActive || NSApp.isActive else { return }
            let pid = running.processIdentifier
            if axProtectedBundleIDs.contains(app.bundleIdentifier)
                || AccessibilityHelper.probeApplicationAXAccess(for: pid) == .apiDisabled {
                axProtectedBundleIDs.insert(app.bundleIdentifier)
                if let cg = AccessibilityHelper.findPrimaryOnScreenCGWindow(for: pid) {
                    updateStageState(.hidden)
                    bindReadOnlyCGWindow(pid: pid, windowID: cg.windowID, liveFrame: cg.cocoaFrame)
                }
                return
            }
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
                    self?.refreshInstalledApps()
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
            updateDisplayLinkPowerState()
            return
        }
        guard !managed.isDetached else {
            updateDisplayLinkPowerState()
            return
        }

        // Reject stale late-finishing unhides (notably Qt WeChat 4.x finishing ~480ms after user already switched away!)
        if let cancelUntil = cancelledUnhides[bundleID], Date() < cancelUntil, selectedApp?.bundleIdentifier != bundleID {
            if cornerParkBundles.contains(bundleID) {
                let pid = running.processIdentifier
                parkAppsInCorner(
                    [(running, cachedMainWindows[pid], cachedMainWindowIDs[pid])],
                    fallbackSize: contentFrame.size,
                    screenFrames: NSScreen.screens.map(\.frame)
                )
            } else {
                DispatchQueue.global(qos: .utility).async { running.hide() }
            }
            if running.isActive,
               let current = selectedApp,
               let curRun = current.runningApplication(),
               !curRun.isHidden {
                suppressExternalActivationUntil = Date().addingTimeInterval(0.35)
                if !curRun.isActive {
                    curRun.activate(options: [])
                    if let curWin = observedWindow {
                        AccessibilityHelper.raiseWindow(curWin)
                    }
                }
                sidebarController?.orderBesideActiveApp(relativeTo: observedWindowID, activePID: observedPID)
            }
            return
        }

        if Date() < suppressExternalActivationUntil {
            // Fast path when the app we just activated finishes activating.
            if selectedApp?.bundleIdentifier == bundleID {
                sidebarController?.orderBesideActiveApp(relativeTo: observedWindowID, activePID: observedPID)
                return
            }
            // Only guard against macOS fallback bounce while an async app switch (`launchPollTask`) is
            // still in flight; once settled, ALWAYS honor a genuine user switch to another managed app
            // (never kick the user out of WeChat back to the previous app or leave `selectedAppID` stale!).
            if launchPollTask != nil,
               let current = selectedApp,
               let curRun = current.runningApplication(),
               !curRun.isHidden {
                if !curRun.isActive {
                    curRun.activate(options: [])
                    if let curWin = observedWindow {
                        AccessibilityHelper.raiseWindow(curWin)
                    }
                }
                sidebarController?.orderBesideActiveApp(relativeTo: observedWindowID, activePID: observedPID)
                return
            }
        }

        // User clicked a notification, Menu Bar item, Dock icon, or Cmd+Tab for this chat app!
        let isSwitchingToDifferentApp = (selectedAppID != managed.id)
        if isSwitchingToDifferentApp {
            selectionEpoch &+= 1
            preSyncGen.bump()
            launchPollTask?.cancel()
            launchPollTask = nil
            axPusher.cancelAll()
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

        if AccessibilityHelper.isTrusted && AccessibilityHelper.probeApplicationAXAccess(for: pid) == .apiDisabled {
            let epoch = selectionEpoch
            axProtectedBundleIDs.insert(managed.bundleIdentifier)
            detachAXObserver()
            readOnlyNeedsPersistAfterDrag = false
            isMaximized = false
            preMaximizeFrame = nil
            if stageState != .hidden {
                updateStageState(.hidden)
            }
            if isSwitchingToDifferentApp {
                hideOtherManagedApps(except: managed.bundleIdentifier)
            }
            if let cg = AccessibilityHelper.findPrimaryOnScreenCGWindow(for: pid) {
                bindReadOnlyCGWindow(pid: pid, windowID: cg.windowID, liveFrame: cg.cocoaFrame)
            } else {
                syncController.resetToIdle(observedAppFrame: nil)
                sidebarController?.orderBesideActiveApp(onlyIfFrontmost: false)
                startReadOnlyCGWindowPoll(pid: pid, epoch: epoch)
            }
            updateDisplayLinkPowerState()
            return
        }

        // Zero-AX fast path when the already-selected app simply re-activates (e.g. closing an image/popup
        // or returning from another app while its main window is already observed and on screen).
        if !isSwitchingToDifferentApp,
           stageState == .hidden,
           observedWindow != nil,
           observedPID == pid,
           let wid = observedWindowID,
           AccessibilityHelper.isWindowOnScreen(windowID: wid) {
            if case .idle = syncController.mode, syncController.lastObservedAppFrame == nil {
                syncController.noteObservedAppBaseline(currentObservedAppFastWindowServerFrame())
            }
            sidebarController?.orderBesideActiveApp(relativeTo: wid, activePID: pid)
            updateDisplayLinkPowerState()
            return
        }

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
                    let actions = syncController.beginProgrammaticShellMove(
                        newWorkspaceFrame: nil,
                        preMoveAppFrame: preFrame,
                        isAppSwitch: true,
                        pushToActiveApp: true,
                        initialPush: false,
                        now: nowTime
                    )
                    executeSyncActions(actions)
                } else {
                    // Already aligned in place (e.g. stacked WeChat/Telegram): stay `.idle` with baseline noted
                    // so we emit ZERO post-switch AX writes while the user starts typing!
                    syncController.resetToIdle(observedAppFrame: preFrame)
                }
            } else if case .idle = syncController.mode, syncController.lastObservedAppFrame == nil {
                syncController.noteObservedAppBaseline(currentObservedAppLiveFrame())
            }

            sidebarController?.orderBesideActiveApp(relativeTo: observedWindowID, activePID: pid)
        } else if isSwitchingToDifferentApp {
            // App is still unhiding / creating its AXWindow (e.g. Qt WeChat 4.x clicked from Menu Bar or Notification):
            // hold `.settlingShell` and snap immediately as soon as the window appears!
            let epoch = selectionEpoch
            executeSyncActions(syncController.beginPendingAppAttach(now: nowTime))
            sidebarController?.orderBesideActiveApp(relativeTo: observedWindowID, activePID: observedPID)
            launchPollTask?.cancel()
            launchPollTask = Task { [weak self] in
                await self?.snapAndActivateAfterUnhide(
                    app: managed,
                    running: running,
                    previousApp: nil,
                    epoch: epoch
                )
            }
        } else {
            sidebarController?.orderBesideActiveApp(relativeTo: observedWindowID, activePID: observedPID)
        }
        updateDisplayLinkPowerState()
    }

    private func handleAppTerminated(_ terminated: NSRunningApplication) {
        clearCachedWindow(for: terminated.processIdentifier)
        if let bundleID = terminated.bundleIdentifier {
            inFlightUnhides.remove(bundleID)
        }
        if observedPID == terminated.processIdentifier {
            detachAXObserver()
            readOnlyNeedsPersistAfterDrag = false
            syncController.resetToIdle(observedAppFrame: nil)
        }
        refreshRunningApps()

        if let current = selectedApp, current.bundleIdentifier == terminated.bundleIdentifier {
            launchPollTask?.cancel()
            launchPollTask = nil
            updateStageState(.notRunning(current))
        }
        updateDisplayLinkPowerState()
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

    private func refreshInstalledApps() {
        let apps = SettingsStore.shared.apps
        var installed: Set<String> = []
        for app in apps {
            if runningBundleIDs.contains(app.bundleIdentifier) || app.resolveAppURL() != nil {
                installed.insert(app.bundleIdentifier)
            }
        }
        if installedBundleIDs != installed {
            installedBundleIDs = installed
        }
    }

    private func observeScreenParameters() {
        screenParamObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let screens = NSScreen.screens
                guard !screens.isEmpty else { return }
                if !self.isWorkspaceHidden,
                   !self.hasActiveReadOnlyCGWindow,
                   !screens.contains(where: { $0.visibleFrame.intersects(self.workspaceFrame) }) {
                    self.resetWindowToCenter()
                }
                self.handleSidebarChangedScreen()
            }
        }
    }

    // MARK: - Accessibility Permission Watcher & Settings Observer

    private func startPermissionWatcher() {
        permissionTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let trusted = AccessibilityHelper.isTrusted
                if trusted != self.hasAccessibilityPermission {
                    self.hasAccessibilityPermission = trusted
                    if trusted {
                        HotkeyManager.shared.installEventTapIfPossible()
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
        timer.tolerance = 0.25
        permissionTimer = timer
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
                    DockBadgeMonitor.shared.refreshOwnDockTileBadge()
                    DockBadgeMonitor.shared.pollOnce()
                }
                if abs(old.sidebarWidth - newSettings.sidebarWidth) > 0.5 {
                    self.syncController.sidebarWidth = CGFloat(newSettings.sidebarWidth)
                    if self.hasActiveReadOnlyCGWindow,
                       let wid = self.observedWindowID,
                       let pid = self.observedPID,
                       let liveFrame = AccessibilityHelper.liveWindowCocoaFrame(windowID: wid) {
                        self.bindReadOnlyCGWindow(pid: pid, windowID: wid, liveFrame: liveFrame)
                    } else {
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
            }
            .store(in: &cancellables)

        SettingsStore.shared.$apps
            .dropFirst()
            .sink { [weak self] apps in
                guard let self else { return }
                self.refreshRunningApps()
                self.refreshInstalledApps()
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
        let bundleID = app.bundleIdentifier
        restoreCornerParkedAppsAsync(to: contentFrame, onlyBundleID: bundleID) {
            app.runningApplication()?.terminate()
        }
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
                restoreCornerParkedAppsAsync(to: contentFrame, onlyBundleID: updated.bundleIdentifier) {
                    updated.runningApplication()?.unhide()
                }
            } else if selectedAppID == updated.id {
                selectApp(updated, allowAutoLaunch: false)
            }
        }
    }
}
