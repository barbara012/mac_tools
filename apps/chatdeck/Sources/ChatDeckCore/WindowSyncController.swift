import CoreGraphics
import Foundation

public struct WindowSyncConfig: Sendable, Equatable {
    public var minimumContentWidth: CGFloat
    public var minimumHeight: CGFloat
    public var minimumObservedAppWidth: CGFloat
    public var minimumObservedAppHeight: CGFloat
    /// Tolerance for suppressing programmatic `windowDidMove` / `windowDidResize` echoes (points).
    public var echoTolerance: CGFloat
    /// Minimum L1 frame delta to treat as a real movement in idle / follow modes (points).
    public var movementEpsilon: CGFloat
    /// Maximum L1 delta between target app frame and `targetContentFrame` to count as converged (points).
    public var settleConvergenceTolerance: CGFloat
    /// Duration target app must stay converged after a shell drag before returning to `.idle` (seconds).
    public var dragSettleStableHold: TimeInterval
    /// Duration target app must stay converged after an app switch/unhide so late bounces get re-pushed (seconds).
    public var switchSettleStableHold: TimeInterval
    /// Maximum duration spent waiting/retrying a shell move before resolving clamps or releasing (seconds).
    public var settleTimeout: TimeInterval
    /// Extra grace beyond `settleTimeout` if AX pusher is still mid-IPC (seconds).
    public var axBusyHardTimeoutExtension: TimeInterval
    /// Interval between retry pushes during `.settlingShell` (seconds).
    public var settleRetryInterval: TimeInterval
    /// Maximum retry pushes during a single `.settlingShell` cycle.
    public var maxSettleRetries: Int
    /// Fallback delay after last shell move when pointer is up to close `.draggingShell` if mouseUp was swallowed.
    public var shellDragEndFallbackDelay: TimeInterval
    /// Max mismatch between window delta and cursor delta to engage 1:1 titlebar prediction (points).
    public var titlebarLockMatchTolerance: CGFloat
    /// Max divergence between cursor prediction and WindowServer bounds before clamping to WindowServer (points).
    public var predictionClampTolerance: CGFloat
    /// Minimum cursor travel before an active chat-app drag may interrupt an in-flight `.settlingShell` (points).
    public var interruptSettleDragThreshold: CGFloat
    /// Debounce after idle external move (e.g. window manager snap) before persisting workspace frame (seconds).
    public var idleExternalPersistDebounce: TimeInterval
    /// Minimum idle external displacement before hiding/parking stacked background apps (points).
    /// Prevents tiny 0.5-7pt relayout jiggles while typing from hiding/parking WeChat or running pre-sync.
    public var idleHideStackedThreshold: CGFloat
    /// Minimum live-frame delta required while mouse is down to promote `.idle` into `.followingApp` (points).
    public var followAppStartThreshold: CGFloat

    public init(
        minimumContentWidth: CGFloat = 520,
        minimumHeight: CGFloat = 460,
        minimumObservedAppWidth: CGFloat = 300,
        minimumObservedAppHeight: CGFloat = 280,
        echoTolerance: CGFloat = 1.5,
        movementEpsilon: CGFloat = 0.5,
        settleConvergenceTolerance: CGFloat = 2.5,
        dragSettleStableHold: TimeInterval = 0.06,
        switchSettleStableHold: TimeInterval = 0.22,
        settleTimeout: TimeInterval = 1.10,
        axBusyHardTimeoutExtension: TimeInterval = 0.50,
        settleRetryInterval: TimeInterval = 0.14,
        maxSettleRetries: Int = 5,
        shellDragEndFallbackDelay: TimeInterval = 0.06,
        titlebarLockMatchTolerance: CGFloat = 6.0,
        predictionClampTolerance: CGFloat = 14.0,
        interruptSettleDragThreshold: CGFloat = 6.0,
        idleExternalPersistDebounce: TimeInterval = 0.14,
        idleHideStackedThreshold: CGFloat = 8.0,
        followAppStartThreshold: CGFloat = 2.0
    ) {
        self.minimumContentWidth = minimumContentWidth
        self.minimumHeight = minimumHeight
        self.minimumObservedAppWidth = minimumObservedAppWidth
        self.minimumObservedAppHeight = minimumObservedAppHeight
        self.echoTolerance = echoTolerance
        self.movementEpsilon = movementEpsilon
        self.settleConvergenceTolerance = settleConvergenceTolerance
        self.dragSettleStableHold = dragSettleStableHold
        self.switchSettleStableHold = switchSettleStableHold
        self.settleTimeout = settleTimeout
        self.axBusyHardTimeoutExtension = axBusyHardTimeoutExtension
        self.settleRetryInterval = settleRetryInterval
        self.maxSettleRetries = maxSettleRetries
        self.shellDragEndFallbackDelay = shellDragEndFallbackDelay
        self.titlebarLockMatchTolerance = titlebarLockMatchTolerance
        self.predictionClampTolerance = predictionClampTolerance
        self.interruptSettleDragThreshold = interruptSettleDragThreshold
        self.idleExternalPersistDebounce = idleExternalPersistDebounce
        self.idleHideStackedThreshold = idleHideStackedThreshold
        self.followAppStartThreshold = followAppStartThreshold
    }
}

public struct ShellDragState: Equatable, Sendable {
    public var generation: UInt64
    public var preDragAppFrame: CGRect?
    public var lastShellMoveAt: TimeInterval
    public var didResize: Bool
    public var isStageWindow: Bool
}

public struct ShellSettleState: Equatable, Sendable {
    public var generation: UInt64
    public var targetWorkspaceFrame: CGRect
    public var targetContentFrame: CGRect
    public var preMoveAppFrame: CGRect?
    public var startedAt: TimeInterval
    public var deadline: TimeInterval
    public var minimumHoldUntil: TimeInterval
    public var stableHoldDuration: TimeInterval
    public var convergedSince: TimeInterval?
    public var lastPushAt: TimeInterval
    public var retryCount: Int
    public var lastRetryAppFrame: CGRect?
    public var lastSampledAppFrame: CGRect?
    public var lastSampleChangedAt: TimeInterval
    public var isAppSwitch: Bool
    /// True while waiting for an async unhide/attach before `mainWin` is available.
    public var awaitingWindowAttach: Bool
}

public struct AppFollowState: Equatable, Sendable {
    public var generation: UInt64
    public var dragStartMouse: CGPoint
    public var dragStartAppFrame: CGRect
    public var lockedGrabOffset: CGPoint?
    public var didMove: Bool
}

public enum WindowDriveMode: Equatable, Sendable {
    case idle
    case draggingShell(ShellDragState)
    case settlingShell(ShellSettleState)
    case followingApp(AppFollowState)
}

public enum WindowSyncAction: Equatable, Sendable {
    case applyOwnWindows(workspaceFrame: CGRect, sidebarFrame: CGRect, contentFrame: CGRect, updateSidebar: Bool, updateStage: Bool)
    case pushActiveApp(generation: UInt64, contentFrame: CGRect, setSize: Bool, fullSettle: Bool)
    case cancelAppPushes
    case refreshActiveAppHandle(generation: UInt64)
    case hideStackedAppsIfNeeded
    case schedulePersistWorkspace(workspaceFrame: CGRect, contentFrame: CGRect)
}

/// Pure, single-authority window orchestration state machine.
/// Ownership is determined strictly by own-window pointer arming (`SidebarPanel.sendEvent` / `StageWindow.sendEvent`)
/// combined with live hardware `NSEvent.pressedMouseButtons` and 120Hz WindowServer bounds — zero reliance on
/// fragile global mouse `CGEventTap` hooks that WindowServer swallows during native cross-monitor drags.
public final class WindowSyncController {
    public let config: WindowSyncConfig

    public private(set) var workspaceFrame: CGRect
    public var sidebarWidth: CGFloat
    public private(set) var mode: WindowDriveMode = .idle
    public private(set) var generation: UInt64 = 0

    /// Last actual frame observed on own windows immediately after a programmatic update.
    public private(set) var lastProgrammaticSidebarFrame: CGRect?
    public private(set) var lastProgrammaticStageFrame: CGRect?

    /// Last settled/observed frame of the active chat app.
    public private(set) var lastObservedAppFrame: CGRect?

    /// True ONLY when a genuine `.leftMouseDown` was delivered directly to ChatDeck's own sidebar/stage window.
    public private(set) var isPointerDownInOwnWindow: Bool = false

    /// True when an idle external move is still waiting for its debounce window to emit `.schedulePersistWorkspace`.
    public var hasPendingIdlePersist: Bool {
        needsPersistAfterIdleMove
    }

    private struct SettleExternalDragProbe {
        let startMouse: CGPoint
        let startAppFrame: CGRect
    }

    private var settleDragProbe: SettleExternalDragProbe?
    private var lastIdleExternalMoveAt: TimeInterval = 0
    private var needsPersistAfterIdleMove: Bool = false

    public init(
        workspaceFrame: CGRect,
        sidebarWidth: CGFloat,
        config: WindowSyncConfig = WindowSyncConfig()
    ) {
        self.workspaceFrame = workspaceFrame
        self.sidebarWidth = sidebarWidth
        self.config = config
    }

    // MARK: - Derived Geometry

    public var sidebarFrame: CGRect {
        CGRect(
            x: workspaceFrame.origin.x,
            y: workspaceFrame.origin.y,
            width: sidebarWidth,
            height: workspaceFrame.size.height
        )
    }

    public var contentFrame: CGRect {
        CGRect(
            x: workspaceFrame.origin.x + sidebarWidth,
            y: workspaceFrame.origin.y,
            width: max(config.minimumContentWidth, workspaceFrame.size.width - sidebarWidth),
            height: max(config.minimumHeight, workspaceFrame.size.height)
        )
    }

    public static func frameDelta(_ a: CGRect, _ b: CGRect) -> CGFloat {
        abs(a.origin.x - b.origin.x)
            + abs(a.origin.y - b.origin.y)
            + abs(a.size.width - b.size.width)
            + abs(a.size.height - b.size.height)
    }

    public static func originDistance(_ a: CGRect, _ b: CGRect) -> CGFloat {
        abs(a.origin.x - b.origin.x) + abs(a.origin.y - b.origin.y)
    }

    /// Ensures the floating sidebar stays visibly reachable on screen when a chat window is snapped flush
    /// against the leftmost edge of the display (e.g. `minX == 0` -> proposed sidebar `minX == -72`).
    /// Preserves negative coordinates in multi-monitor setups whenever a neighboring display already covers
    /// at least half of the sidebar's width.
    public static func visibleSidebarFrame(for proposed: CGRect, screens: [CGRect]) -> CGRect {
        guard !screens.isEmpty, proposed.width > 0, proposed.height > 0 else { return proposed }

        var coveredWidth: CGFloat = 0
        for screen in screens {
            let inter = proposed.intersection(screen)
            if !inter.isNull && !inter.isEmpty {
                coveredWidth += inter.width
            }
        }
        if coveredWidth >= proposed.width * 0.5 {
            return proposed
        }

        // Find the screen overlapping the adjacent content window (just to the right of the sidebar),
        // or fall back to the horizontally closest screen.
        let rightEdgeProbe = CGPoint(x: proposed.maxX + 4, y: proposed.midY)
        let hostScreen = screens.first(where: { $0.contains(rightEdgeProbe) })
            ?? screens.min(by: { lhs, rhs in
                let dL = abs(proposed.midX - min(max(proposed.midX, lhs.minX), lhs.maxX))
                    + abs(proposed.midY - min(max(proposed.midY, lhs.minY), lhs.maxY))
                let dR = abs(proposed.midX - min(max(proposed.midX, rhs.minX), rhs.maxX))
                    + abs(proposed.midY - min(max(proposed.midY, rhs.minY), rhs.maxY))
                return dL < dR
            })

        guard let host = hostScreen else { return proposed }
        let clampedX = min(max(proposed.origin.x, host.minX), max(host.minX, host.maxX - proposed.width))
        return CGRect(x: clampedX, y: proposed.origin.y, width: proposed.width, height: proposed.height)
    }

    /// Distinguishes a genuine OS/app clamp (min-size or screen-edge near target on the SAME display) from
    /// an unresponsive, lagging, or cross-display-stuck app still sitting on the previous monitor.
    public static func isPlausibleClampedResult(
        actual: CGRect,
        target: CGRect,
        preMove: CGRect?,
        isStationary: Bool,
        onSameDisplay: Bool = true,
        minimumWidth: CGFloat = 300,
        minimumHeight: CGFloat = 280
    ) -> Bool {
        guard onSameDisplay,
              isStationary,
              actual.width >= minimumWidth,
              actual.height >= minimumHeight else {
            return false
        }

        // Case 1: App anchored at our AX top-left corner `(minX, maxY)` and expanded for minimum width/height.
        let topLeftDelta = abs(actual.minX - target.minX) + abs(actual.maxY - target.maxY)
        if topLeftDelta <= 6.0 && (actual.width > target.width + 1.5 || actual.height > target.height + 1.5) {
            return true
        }

        // Case 2: Screen-edge / menu-bar / Dock clamp near target (must have actually moved away from `preMove`).
        let distToTarget = originDistance(actual, target)
        if let pre = preMove {
            let movedFromPre = originDistance(actual, pre)
            let preDistToTarget = originDistance(pre, target)
            guard movedFromPre > 6.0, distToTarget < preDistToTarget else {
                return false
            }
            return distToTarget <= 240.0
        }

        return distToTarget <= 120.0
    }

    // MARK: - Baseline & Programmatic Frame Hooks

    public func setWorkspaceFrameDirectly(_ rect: CGRect) {
        workspaceFrame = rect
    }

    public func noteProgrammaticOwnWindowFrames(
        sidebarActual: CGRect?,
        stageActual: CGRect?
    ) {
        if let sidebarActual {
            lastProgrammaticSidebarFrame = sidebarActual
        }
        if let stageActual {
            lastProgrammaticStageFrame = stageActual
        }
    }

    public func noteObservedAppBaseline(_ appFrame: CGRect?) {
        lastObservedAppFrame = appFrame
    }

    /// Reverse-locks the workspace (sidebar height, sidebar position, and shared content footprint)
    /// to an OS-protected window that cannot be pushed via Accessibility (e.g. Apple Messages on macOS 26/27).
    /// Returns `true` when `workspaceFrame` moved by more than `config.movementEpsilon`.
    @discardableResult
    public func adoptReadOnlyAppFrame(_ appFrame: CGRect) -> Bool {
        guard appFrame.width >= config.minimumObservedAppWidth,
              appFrame.height >= config.minimumObservedAppHeight else {
            return false
        }
        let proposed = CGRect(
            x: round(appFrame.origin.x - sidebarWidth),
            y: round(appFrame.origin.y),
            width: round(sidebarWidth + max(config.minimumContentWidth, appFrame.size.width)),
            height: round(max(config.minimumHeight, appFrame.size.height))
        )
        let changed = Self.frameDelta(proposed, workspaceFrame) > config.movementEpsilon
        workspaceFrame = proposed
        lastObservedAppFrame = appFrame
        mode = .idle
        settleDragProbe = nil
        isPointerDownInOwnWindow = false
        needsPersistAfterIdleMove = false
        return changed
    }

    public func resetToIdle(observedAppFrame: CGRect? = nil) {
        mode = .idle
        settleDragProbe = nil
        isPointerDownInOwnWindow = false
        needsPersistAfterIdleMove = false
        if let observedAppFrame {
            lastObservedAppFrame = observedAppFrame
        }
    }

    // MARK: - Shell-Initiated Operations (Sidebar / Stage / Switch / Maximize / Reset)

    /// Called strictly from `SidebarPanel.sendEvent(.leftMouseDown)`, `StageWindow.sendEvent(.leftMouseDown)`,
    /// or `windowWillStartLiveResize`.
    public func beginOwnWindowInteraction(
        isLiveResize: Bool,
        isStageWindow: Bool = false,
        currentAppFrame: CGRect?,
        now: TimeInterval
    ) -> [WindowSyncAction] {
        isPointerDownInOwnWindow = true
        settleDragProbe = nil
        needsPersistAfterIdleMove = false

        var actions: [WindowSyncAction] = []
        if case .followingApp = mode {
            mode = .idle
        }
        if isLiveResize {
            generation &+= 1
            mode = .draggingShell(ShellDragState(
                generation: generation,
                preDragAppFrame: currentAppFrame ?? lastObservedAppFrame,
                lastShellMoveAt: now,
                didResize: true,
                isStageWindow: isStageWindow
            ))
            actions.append(.hideStackedAppsIfNeeded)
        }
        return actions
    }

    /// Called when `SidebarWindowController` receives `windowDidMove` or `windowDidResize`.
    public func handleSidebarFrameChanged(
        _ newSidebarFrame: CGRect,
        isResize: Bool,
        isInLiveResize: Bool,
        currentAppFrame: CGRect?,
        now: TimeInterval
    ) -> [WindowSyncAction] {
        // Gate 1: Never allow sidebar callbacks to fight an active external chat-app drag.
        if case .followingApp = mode {
            return []
        }

        let ownWindowArmed = isInLiveResize || isPointerDownInOwnWindow

        // Gate 2 (CRITICAL): Only genuine user interactions on ChatDeck's own sidebar (`SidebarPanel.sendEvent`
        // or `windowWillStartLiveResize`) may ever move `workspaceFrame` or push coordinates to the active chat app!
        // Any unarmed `windowDidMove` (whether mid-drag, right after drop, or >0.25s later after a macOS Space
        // animation / menu-bar seam clamp) MUST be ignored unconditionally so it can NEVER yank an app window back!
        guard ownWindowArmed else {
            return []
        }

        // Gate 3: Reject deferred/async echoes of our own programmatic frame updates.
        if let prog = lastProgrammaticSidebarFrame,
           Self.frameDelta(newSidebarFrame, prog) <= config.echoTolerance {
            return []
        }
        let minDelta: CGFloat
        if case .draggingShell = mode {
            minDelta = 0.25
        } else {
            minDelta = config.movementEpsilon
        }
        if Self.frameDelta(newSidebarFrame, sidebarFrame) < minDelta {
            return []
        }

        // Valid user-armed sidebar move/resize!
        lastProgrammaticSidebarFrame = nil
        settleDragProbe = nil
        needsPersistAfterIdleMove = false

        let newHeight = max(config.minimumHeight, newSidebarFrame.height)
        workspaceFrame = CGRect(
            x: newSidebarFrame.origin.x,
            y: newSidebarFrame.origin.y,
            width: workspaceFrame.width,
            height: newHeight
        )

        let gen: UInt64
        if case .draggingShell(var drag) = mode, !drag.isStageWindow {
            drag.lastShellMoveAt = now
            drag.didResize = drag.didResize || isResize
            mode = .draggingShell(drag)
            gen = drag.generation
        } else {
            generation &+= 1
            gen = generation
            mode = .draggingShell(ShellDragState(
                generation: gen,
                preDragAppFrame: currentAppFrame ?? lastObservedAppFrame,
                lastShellMoveAt: now,
                didResize: isResize,
                isStageWindow: false
            ))
        }
        return [
            .hideStackedAppsIfNeeded,
            .applyOwnWindows(
                workspaceFrame: workspaceFrame,
                sidebarFrame: sidebarFrame,
                contentFrame: contentFrame,
                updateSidebar: false,
                updateStage: true
            ),
            .pushActiveApp(
                generation: gen,
                contentFrame: contentFrame,
                setSize: isResize,
                fullSettle: false
            )
        ]
    }

    /// Called when `StageWindowController` receives `windowDidMove` or `windowDidResize`.
    public func handleStageFrameChanged(
        _ newStageFrame: CGRect,
        isInLiveResize: Bool,
        now: TimeInterval
    ) -> [WindowSyncAction] {
        if case .followingApp = mode {
            return []
        }

        let ownWindowArmed = isInLiveResize || isPointerDownInOwnWindow
        guard ownWindowArmed else {
            return []
        }

        if Self.frameDelta(newStageFrame, contentFrame) <= config.echoTolerance {
            return []
        }
        if let prog = lastProgrammaticStageFrame,
           Self.frameDelta(newStageFrame, prog) <= config.echoTolerance {
            return []
        }

        lastProgrammaticStageFrame = nil
        settleDragProbe = nil
        needsPersistAfterIdleMove = false

        let clampedW = max(config.minimumContentWidth, newStageFrame.width)
        let clampedH = max(config.minimumHeight, newStageFrame.height)
        workspaceFrame = CGRect(
            x: newStageFrame.origin.x - sidebarWidth,
            y: newStageFrame.origin.y,
            width: sidebarWidth + clampedW,
            height: clampedH
        )

        if case .draggingShell(var drag) = mode, drag.isStageWindow {
            drag.lastShellMoveAt = now
            mode = .draggingShell(drag)
        } else {
            generation &+= 1
            mode = .draggingShell(ShellDragState(
                generation: generation,
                preDragAppFrame: nil,
                lastShellMoveAt: now,
                didResize: true,
                isStageWindow: true
            ))
        }
        return [
            .applyOwnWindows(
                workspaceFrame: workspaceFrame,
                sidebarFrame: sidebarFrame,
                contentFrame: contentFrame,
                updateSidebar: true,
                updateStage: false
            )
        ]
    }

    /// Called when an own-window drag or live resize finishes (`sendEvent(.leftMouseUp)` or `windowDidEndLiveResize`).
    public func endOwnWindowInteraction(hasActiveNativeWindow: Bool, now: TimeInterval) -> [WindowSyncAction] {
        isPointerDownInOwnWindow = false
        guard case .draggingShell(let drag) = mode else {
            return []
        }

        if drag.isStageWindow || !hasActiveNativeWindow {
            mode = .idle
            return [.schedulePersistWorkspace(workspaceFrame: workspaceFrame, contentFrame: contentFrame)]
        }

        return enterSettlingShell(
            preMoveAppFrame: drag.preDragAppFrame,
            isAppSwitch: false,
            awaitingWindowAttach: false,
            updateSidebar: false,
            updateStage: false,
            initialPush: true,
            now: now
        )
    }

    /// Marks the start of an async app switch/unhide so external ticks cannot touch `workspaceFrame`
    /// while the target app is unhiding or creating its window.
    public func beginPendingAppAttach(now: TimeInterval) -> [WindowSyncAction] {
        settleDragProbe = nil
        needsPersistAfterIdleMove = false
        generation &+= 1
        let gen = generation
        mode = .settlingShell(ShellSettleState(
            generation: gen,
            targetWorkspaceFrame: workspaceFrame,
            targetContentFrame: contentFrame,
            preMoveAppFrame: nil,
            startedAt: now,
            deadline: now + 3.0,
            minimumHoldUntil: now + config.switchSettleStableHold,
            stableHoldDuration: config.switchSettleStableHold,
            convergedSince: nil,
            lastPushAt: now,
            retryCount: 0,
            lastRetryAppFrame: nil,
            lastSampledAppFrame: nil,
            lastSampleChangedAt: now,
            isAppSwitch: true,
            awaitingWindowAttach: true
        ))
        return [.cancelAppPushes]
    }

    /// Starts a programmatic shell-driven move/snap (e.g. `finalizeAttachFocus`, `toggleMaximize`,
    /// `resetWindowToCenter`, `realignActiveApp`, `sidebarWidth` change).
    public func beginProgrammaticShellMove(
        newWorkspaceFrame: CGRect? = nil,
        preMoveAppFrame: CGRect?,
        isAppSwitch: Bool,
        pushToActiveApp: Bool = true,
        initialPush: Bool = true,
        now: TimeInterval
    ) -> [WindowSyncAction] {
        settleDragProbe = nil
        needsPersistAfterIdleMove = false

        var applyOwn = false
        if let newWorkspaceFrame {
            workspaceFrame = newWorkspaceFrame
            applyOwn = true
        }

        if !pushToActiveApp {
            mode = .idle
            var actions: [WindowSyncAction] = [.cancelAppPushes]
            if applyOwn {
                actions.append(.applyOwnWindows(
                    workspaceFrame: workspaceFrame,
                    sidebarFrame: sidebarFrame,
                    contentFrame: contentFrame,
                    updateSidebar: true,
                    updateStage: true
                ))
            }
            actions.append(.schedulePersistWorkspace(workspaceFrame: workspaceFrame, contentFrame: contentFrame))
            return actions
        }

        return enterSettlingShell(
            preMoveAppFrame: preMoveAppFrame,
            isAppSwitch: isAppSwitch,
            awaitingWindowAttach: false,
            updateSidebar: applyOwn,
            updateStage: applyOwn,
            initialPush: initialPush,
            now: now
        )
    }

    private func enterSettlingShell(
        preMoveAppFrame: CGRect?,
        isAppSwitch: Bool,
        awaitingWindowAttach: Bool,
        updateSidebar: Bool,
        updateStage: Bool,
        initialPush: Bool,
        now: TimeInterval
    ) -> [WindowSyncAction] {
        generation &+= 1
        let gen = generation
        let stableHold = isAppSwitch ? config.switchSettleStableHold : config.dragSettleStableHold
        let minHold = isAppSwitch ? (now + config.switchSettleStableHold) : now

        mode = .settlingShell(ShellSettleState(
            generation: gen,
            targetWorkspaceFrame: workspaceFrame,
            targetContentFrame: contentFrame,
            preMoveAppFrame: preMoveAppFrame,
            startedAt: now,
            deadline: now + config.settleTimeout,
            minimumHoldUntil: minHold,
            stableHoldDuration: stableHold,
            convergedSince: nil,
            lastPushAt: initialPush ? now : (now - config.settleRetryInterval),
            retryCount: 0,
            lastRetryAppFrame: nil,
            lastSampledAppFrame: nil,
            lastSampleChangedAt: now,
            isAppSwitch: isAppSwitch,
            awaitingWindowAttach: awaitingWindowAttach
        ))

        var actions: [WindowSyncAction] = [.cancelAppPushes]
        if updateSidebar || updateStage {
            actions.append(.applyOwnWindows(
                workspaceFrame: workspaceFrame,
                sidebarFrame: sidebarFrame,
                contentFrame: contentFrame,
                updateSidebar: updateSidebar,
                updateStage: updateStage
            ))
        }
        if !awaitingWindowAttach && initialPush {
            actions.append(.pushActiveApp(
                generation: gen,
                contentFrame: contentFrame,
                setSize: true,
                fullSettle: true
            ))
        }
        return actions
    }

    // MARK: - Single Hardware VSYNC Engine (120Hz/144Hz)

    public func tickVSync(
        now: TimeInterval,
        activeAppLiveFrame: CGRect?,
        isActiveAppResizable: Bool,
        hasActiveNativeWindow: Bool,
        isAXPusherIdle: Bool,
        isMouseDown: Bool,
        isOwnWindowInLiveResize: Bool,
        currentMouseLocation: CGPoint,
        isActiveAppOnTargetDisplay: Bool = true
    ) -> [WindowSyncAction] {
        switch mode {
        case .draggingShell(let drag):
            // Never read or follow external app while dragging own window!
            // Fallback end-of-drag detection if AppKit's private window-drag loop swallowed leftMouseUp.
            if !isMouseDown && !isOwnWindowInLiveResize
                && (now - drag.lastShellMoveAt) >= config.shellDragEndFallbackDelay {
                return endOwnWindowInteraction(hasActiveNativeWindow: hasActiveNativeWindow, now: now)
            }
            return []

        case .settlingShell(var settle):
            if isPointerDownInOwnWindow && !isMouseDown && !isOwnWindowInLiveResize {
                isPointerDownInOwnWindow = false
            }
            if settle.awaitingWindowAttach {
                if now >= settle.deadline {
                    mode = .idle
                }
                return []
            }

            // Allow a genuine user drag of the active chat app to interrupt `.settlingShell` cleanly
            // WITHOUT breaking simple clicks inside the chat app to type!
            if isActiveAppResizable, let liveFrame = activeAppLiveFrame,
               isMouseDown && !isPointerDownInOwnWindow && !isOwnWindowInLiveResize {
                if let probe = settleDragProbe {
                    let mouseDX = currentMouseLocation.x - probe.startMouse.x
                    let mouseDY = currentMouseLocation.y - probe.startMouse.y
                    let mouseDist = hypot(mouseDX, mouseDY)
                    if mouseDist >= config.interruptSettleDragThreshold {
                        let resized = abs(liveFrame.width - probe.startAppFrame.width) > 1.0
                            || abs(liveFrame.height - probe.startAppFrame.height) > 1.0
                        let winDX = liveFrame.origin.x - probe.startAppFrame.origin.x
                        let winDY = liveFrame.origin.y - probe.startAppFrame.origin.y
                        let winDist = hypot(winDX, winDY)
                        // Interrupt as soon as the window genuinely moves with the cursor (even during fast flicks
                        // or across monitor seams where WindowServer lags cursor by >14pt!).
                        let movingWithCursor = winDist >= 3.0 && (winDX * mouseDX + winDY * mouseDY) > 0
                        if resized || movingWithCursor {
                            settleDragProbe = nil
                            return promoteToFollowingApp(
                                startMouse: probe.startMouse,
                                startAppFrame: probe.startAppFrame,
                                currentMouse: currentMouseLocation,
                                liveFrame: liveFrame,
                                cancelPushes: true,
                                applyInitialFrame: true
                            )
                        }
                    }
                } else if liveFrame.insetBy(dx: -24, dy: -24).contains(currentMouseLocation) {
                    settleDragProbe = SettleExternalDragProbe(
                        startMouse: currentMouseLocation,
                        startAppFrame: liveFrame
                    )
                }
            } else {
                settleDragProbe = nil
            }

            if !isActiveAppResizable {
                if isAXPusherIdle && now >= settle.minimumHoldUntil {
                    lastObservedAppFrame = activeAppLiveFrame
                    mode = .idle
                    return [.schedulePersistWorkspace(workspaceFrame: workspaceFrame, contentFrame: contentFrame)]
                }
                if now >= settle.deadline {
                    lastObservedAppFrame = activeAppLiveFrame
                    mode = .idle
                }
                return []
            }

            if !isAXPusherIdle {
                if now >= settle.deadline + config.axBusyHardTimeoutExtension {
                    lastObservedAppFrame = activeAppLiveFrame
                    mode = .idle
                    return [.schedulePersistWorkspace(workspaceFrame: workspaceFrame, contentFrame: contentFrame)]
                }
                return []
            }

            guard let liveFrame = activeAppLiveFrame else {
                if now >= settle.deadline {
                    mode = .idle
                    return [.schedulePersistWorkspace(workspaceFrame: workspaceFrame, contentFrame: contentFrame)]
                }
                return []
            }

            if let prevSample = settle.lastSampledAppFrame {
                if Self.frameDelta(liveFrame, prevSample) > config.movementEpsilon {
                    settle.lastSampledAppFrame = liveFrame
                    settle.lastSampleChangedAt = now
                }
            } else {
                settle.lastSampledAppFrame = liveFrame
                settle.lastSampleChangedAt = now
            }

            let delta = Self.frameDelta(liveFrame, settle.targetContentFrame)
            if delta <= config.settleConvergenceTolerance {
                if settle.convergedSince == nil {
                    settle.convergedSince = now
                }
                mode = .settlingShell(settle)

                if now >= settle.minimumHoldUntil,
                   let conv = settle.convergedSince,
                   (now - conv) >= settle.stableHoldDuration {
                    lastObservedAppFrame = liveFrame
                    settleDragProbe = nil
                    mode = .idle
                    return [.schedulePersistWorkspace(workspaceFrame: workspaceFrame, contentFrame: contentFrame)]
                }
                return []
            }

            settle.convergedSince = nil

            if now < settle.deadline {
                // Early deterministic-clamp convergence: if a previous retry produced zero frame movement and
                // the app is already stationary at a valid min-size/screen-edge clamp on the target display,
                // adopt once immediately instead of firing 3-4 redundant AX writes while the user is typing.
                let isStationary = (now - settle.lastSampleChangedAt) >= 0.08
                if settle.retryCount >= 1,
                   let prevRetryFrame = settle.lastRetryAppFrame,
                   (now - settle.lastPushAt) >= config.settleRetryInterval,
                   Self.frameDelta(liveFrame, prevRetryFrame) <= 1.0,
                   Self.isPlausibleClampedResult(
                       actual: liveFrame,
                       target: settle.targetContentFrame,
                       preMove: settle.preMoveAppFrame,
                       isStationary: isStationary,
                       onSameDisplay: isActiveAppOnTargetDisplay,
                       minimumWidth: config.minimumObservedAppWidth,
                       minimumHeight: config.minimumObservedAppHeight
                   ),
                   let proposed = workspaceFrameFromAppFrame(liveFrame) {
                    lastObservedAppFrame = liveFrame
                    settleDragProbe = nil
                    mode = .idle
                    workspaceFrame = proposed
                    return [
                        .applyOwnWindows(
                            workspaceFrame: workspaceFrame,
                            sidebarFrame: sidebarFrame,
                            contentFrame: contentFrame,
                            updateSidebar: true,
                            updateStage: true
                        ),
                        .schedulePersistWorkspace(workspaceFrame: workspaceFrame, contentFrame: contentFrame)
                    ]
                }

                var actions: [WindowSyncAction] = []
                // Never fire a settle retry push while the user is actively holding/dragging the chat app window!
                let userActivelyDraggingApp = (settleDragProbe != nil) && isMouseDown
                    && !isPointerDownInOwnWindow && !isOwnWindowInLiveResize
                    && {
                        guard let probe = settleDragProbe else { return false }
                        return hypot(currentMouseLocation.x - probe.startMouse.x, currentMouseLocation.y - probe.startMouse.y) >= config.interruptSettleDragThreshold
                    }()
                if !userActivelyDraggingApp
                    && (now - settle.lastPushAt) >= config.settleRetryInterval
                    && settle.retryCount < config.maxSettleRetries {
                    settle.retryCount += 1
                    settle.lastPushAt = now
                    settle.lastRetryAppFrame = liveFrame
                    if settle.retryCount == 2,
                       let pre = settle.preMoveAppFrame,
                       Self.frameDelta(liveFrame, pre) <= 2.0 {
                        actions.append(.refreshActiveAppHandle(generation: settle.generation))
                    }
                    actions.append(.pushActiveApp(
                        generation: settle.generation,
                        contentFrame: settle.targetContentFrame,
                        setSize: true,
                        fullSettle: true
                    ))
                }
                mode = .settlingShell(settle)
                return actions
            }

            // Deadline reached after retries: adopt ONLY if plausible clamp on the SAME display;
            // NEVER jump ChatDeck back to an old position or old display!
            let isStationary = (now - settle.lastSampleChangedAt) >= 0.08
            let shouldAdopt = Self.isPlausibleClampedResult(
                actual: liveFrame,
                target: settle.targetContentFrame,
                preMove: settle.preMoveAppFrame,
                isStationary: isStationary,
                onSameDisplay: isActiveAppOnTargetDisplay,
                minimumWidth: config.minimumObservedAppWidth,
                minimumHeight: config.minimumObservedAppHeight
            )

            lastObservedAppFrame = liveFrame
            settleDragProbe = nil
            mode = .idle

            if shouldAdopt, let proposed = workspaceFrameFromAppFrame(liveFrame) {
                workspaceFrame = proposed
                return [
                    .applyOwnWindows(
                        workspaceFrame: workspaceFrame,
                        sidebarFrame: sidebarFrame,
                        contentFrame: contentFrame,
                        updateSidebar: true,
                        updateStage: true
                    ),
                    .schedulePersistWorkspace(workspaceFrame: workspaceFrame, contentFrame: contentFrame)
                ]
            } else {
                return [.schedulePersistWorkspace(workspaceFrame: workspaceFrame, contentFrame: contentFrame)]
            }

        case .followingApp(let follow):
            if isPointerDownInOwnWindow && !isMouseDown && !isOwnWindowInLiveResize {
                isPointerDownInOwnWindow = false
            }
            if !isMouseDown {
                return finishFollowingApp(follow: follow, liveFrame: activeAppLiveFrame)
            }
            guard isActiveAppResizable, let liveFrame = activeAppLiveFrame else { return [] }
            return stepFollowingApp(mousePoint: currentMouseLocation, liveFrame: liveFrame)

        case .idle:
            if isPointerDownInOwnWindow && !isMouseDown && !isOwnWindowInLiveResize {
                isPointerDownInOwnWindow = false
            }
            guard isActiveAppResizable, let liveFrame = activeAppLiveFrame else { return [] }

            guard let baseline = lastObservedAppFrame else {
                lastObservedAppFrame = liveFrame
                return []
            }

            let movedFromBaseline = Self.frameDelta(liveFrame, baseline)
            if movedFromBaseline >= config.movementEpsilon {
                // If an app is stranded on an old screen after a failed cross-display push, ignore tiny
                // layout jiggles (< 15pt) so a 1px relayout never teleports ChatDeck back to the old screen.
                if !isActiveAppOnTargetDisplay && !isMouseDown && Self.originDistance(liveFrame, baseline) < 15.0 {
                    lastObservedAppFrame = liveFrame
                    return []
                }

                // Hardware mouse button is held OUTSIDE ChatDeck's own windows and the active chat app moved/resized:
                // promote immediately into `.followingApp` so any WindowServer sidebar clamping at display seams is
                // 100% locked out for the entire drag! Require >= followAppStartThreshold so subpixel relayouts
                // while clicking/selecting text inside the chat app never false-trigger drag tracking.
                if isMouseDown && !isPointerDownInOwnWindow && !isOwnWindowInLiveResize
                    && movedFromBaseline >= config.followAppStartThreshold {
                    return promoteToFollowingApp(
                        startMouse: currentMouseLocation,
                        startAppFrame: liveFrame,
                        currentMouse: currentMouseLocation,
                        liveFrame: liveFrame,
                        cancelPushes: false,
                        applyInitialFrame: true
                    )
                }

                return applyIdleExternalAppMove(liveFrame: liveFrame, now: now)
            }

            if needsPersistAfterIdleMove && (now - lastIdleExternalMoveAt) >= config.idleExternalPersistDebounce {
                needsPersistAfterIdleMove = false
                return [.schedulePersistWorkspace(workspaceFrame: workspaceFrame, contentFrame: contentFrame)]
            }

            return []
        }
    }

    /// Called by `AXObserver` on `kAXMovedNotification` / `kAXResizedNotification`.
    /// Silenced in `.draggingShell`, `.settlingShell`, `.followingApp`, AND whenever the hardware mouse button
    /// is currently held down outside own windows (so 120Hz `tickVSync` owns `.idle -> .followingApp` promotion!).
    public func handleAXExternalAppMoved(
        liveFrame: CGRect?,
        isActiveAppResizable: Bool,
        isMouseDown: Bool = false,
        isOwnWindowInLiveResize: Bool = false,
        now: TimeInterval
    ) -> [WindowSyncAction] {
        guard case .idle = mode, isActiveAppResizable, let liveFrame else { return [] }
        if isMouseDown && !isPointerDownInOwnWindow && !isOwnWindowInLiveResize {
            return []
        }
        guard let baseline = lastObservedAppFrame else {
            lastObservedAppFrame = liveFrame
            return []
        }
        guard Self.frameDelta(liveFrame, baseline) >= config.movementEpsilon else { return [] }
        return applyIdleExternalAppMove(liveFrame: liveFrame, now: now)
    }

    // MARK: - Private App-Following Helpers

    private func promoteToFollowingApp(
        startMouse: CGPoint,
        startAppFrame: CGRect,
        currentMouse: CGPoint,
        liveFrame: CGRect,
        cancelPushes: Bool,
        applyInitialFrame: Bool = false
    ) -> [WindowSyncAction] {
        generation &+= 1
        needsPersistAfterIdleMove = false
        var follow = AppFollowState(
            generation: generation,
            dragStartMouse: startMouse,
            dragStartAppFrame: startAppFrame,
            lockedGrabOffset: nil,
            didMove: false
        )

        var actions: [WindowSyncAction] = cancelPushes ? [.cancelAppPushes] : []
        if applyInitialFrame {
            lastObservedAppFrame = liveFrame
            if let proposed = workspaceFrameFromAppFrame(liveFrame),
               Self.frameDelta(proposed, workspaceFrame) >= 0.25 {
                workspaceFrame = proposed
                follow.didMove = true
                actions.append(.hideStackedAppsIfNeeded)
                actions.append(.applyOwnWindows(
                    workspaceFrame: workspaceFrame,
                    sidebarFrame: sidebarFrame,
                    contentFrame: contentFrame,
                    updateSidebar: true,
                    updateStage: true
                ))
            }
            mode = .followingApp(follow)
            return actions
        }

        mode = .followingApp(follow)
        actions.append(contentsOf: stepFollowingApp(mousePoint: currentMouse, liveFrame: liveFrame))
        return actions
    }

    private func stepFollowingApp(mousePoint: CGPoint, liveFrame: CGRect) -> [WindowSyncAction] {
        guard case .followingApp(var follow) = mode else { return [] }
        guard liveFrame.width >= config.minimumObservedAppWidth,
              liveFrame.height >= config.minimumObservedAppHeight else {
            return []
        }

        let movedX = abs(liveFrame.origin.x - follow.dragStartAppFrame.origin.x)
        let movedY = abs(liveFrame.origin.y - follow.dragStartAppFrame.origin.y)
        let resizedW = abs(liveFrame.width - follow.dragStartAppFrame.width)
        let resizedH = abs(liveFrame.height - follow.dragStartAppFrame.height)
        let didChange = movedX > config.movementEpsilon
            || movedY > config.movementEpsilon
            || resizedW > config.movementEpsilon
            || resizedH > config.movementEpsilon

        guard didChange || follow.didMove else { return [] }

        var actions: [WindowSyncAction] = [.hideStackedAppsIfNeeded]
        let targetAppFrame: CGRect

        if resizedW > config.movementEpsilon || resizedH > config.movementEpsilon {
            follow.lockedGrabOffset = nil
            targetAppFrame = liveFrame
        } else {
            if follow.lockedGrabOffset == nil {
                let winDX = liveFrame.origin.x - follow.dragStartAppFrame.origin.x
                let winDY = liveFrame.origin.y - follow.dragStartAppFrame.origin.y
                let mouseDX = mousePoint.x - follow.dragStartMouse.x
                let mouseDY = mousePoint.y - follow.dragStartMouse.y
                if hypot(winDX, winDY) >= 3.0
                    && hypot(mouseDX, mouseDY) >= 3.0
                    && abs(winDX - mouseDX) < config.titlebarLockMatchTolerance
                    && abs(winDY - mouseDY) < config.titlebarLockMatchTolerance {
                    follow.lockedGrabOffset = CGPoint(
                        x: follow.dragStartAppFrame.origin.x - follow.dragStartMouse.x,
                        y: follow.dragStartAppFrame.origin.y - follow.dragStartMouse.y
                    )
                }
            }

            if let offset = follow.lockedGrabOffset {
                let predX = mousePoint.x + offset.x
                let predY = mousePoint.y + offset.y
                let finalX = abs(predX - liveFrame.origin.x) <= config.predictionClampTolerance ? predX : liveFrame.origin.x
                let finalY = abs(predY - liveFrame.origin.y) <= config.predictionClampTolerance ? predY : liveFrame.origin.y
                targetAppFrame = CGRect(x: finalX, y: finalY, width: liveFrame.width, height: liveFrame.height)
            } else {
                targetAppFrame = liveFrame
            }
        }

        lastObservedAppFrame = liveFrame
        if let proposed = workspaceFrameFromAppFrame(targetAppFrame),
           Self.frameDelta(proposed, workspaceFrame) >= 0.25 {
            workspaceFrame = proposed
            follow.didMove = true
            actions.append(.applyOwnWindows(
                workspaceFrame: workspaceFrame,
                sidebarFrame: sidebarFrame,
                contentFrame: contentFrame,
                updateSidebar: true,
                updateStage: true
            ))
        }

        mode = .followingApp(follow)
        return actions
    }

    private func finishFollowingApp(follow: AppFollowState, liveFrame: CGRect?) -> [WindowSyncAction] {
        mode = .idle
        var actions: [WindowSyncAction] = []

        var emittedOwnWindows = false
        if let liveFrame,
           liveFrame.width >= config.minimumObservedAppWidth,
           liveFrame.height >= config.minimumObservedAppHeight {
            lastObservedAppFrame = liveFrame
            if let proposed = workspaceFrameFromAppFrame(liveFrame),
               Self.frameDelta(proposed, workspaceFrame) >= 0.25 {
                workspaceFrame = proposed
                actions.append(.applyOwnWindows(
                    workspaceFrame: workspaceFrame,
                    sidebarFrame: sidebarFrame,
                    contentFrame: contentFrame,
                    updateSidebar: true,
                    updateStage: true
                ))
                emittedOwnWindows = true
            }
        }

        if follow.didMove {
            if !emittedOwnWindows {
                // Re-apply own windows once on drop so any transient WindowServer seam clamp on
                // SidebarPanel during a cross-monitor drag snaps cleanly onto the final display.
                actions.append(.applyOwnWindows(
                    workspaceFrame: workspaceFrame,
                    sidebarFrame: sidebarFrame,
                    contentFrame: contentFrame,
                    updateSidebar: true,
                    updateStage: true
                ))
            }
            actions.append(.schedulePersistWorkspace(workspaceFrame: workspaceFrame, contentFrame: contentFrame))
        }
        return actions
    }

    private func applyIdleExternalAppMove(liveFrame: CGRect, now: TimeInterval) -> [WindowSyncAction] {
        lastObservedAppFrame = liveFrame
        guard let proposed = workspaceFrameFromAppFrame(liveFrame) else {
            return []
        }
        let workspaceDelta = Self.frameDelta(proposed, workspaceFrame)
        guard workspaceDelta >= 0.25 else {
            return []
        }

        workspaceFrame = proposed
        lastIdleExternalMoveAt = now
        needsPersistAfterIdleMove = true

        var actions: [WindowSyncAction] = []
        // Only hide/park stacked background apps when the window actually relocated or resized noticeably;
        // sub-8pt relayout tweaks while typing must never hide/park WeChat or trigger pre-sync.
        if workspaceDelta >= config.idleHideStackedThreshold {
            actions.append(.hideStackedAppsIfNeeded)
        }
        actions.append(.applyOwnWindows(
            workspaceFrame: workspaceFrame,
            sidebarFrame: sidebarFrame,
            contentFrame: contentFrame,
            updateSidebar: true,
            updateStage: true
        ))
        return actions
    }

    private func workspaceFrameFromAppFrame(_ appCocoaFrame: CGRect) -> CGRect? {
        guard appCocoaFrame.width >= config.minimumObservedAppWidth,
              appCocoaFrame.height >= config.minimumObservedAppHeight else {
            return nil
        }
        return CGRect(
            x: appCocoaFrame.origin.x - sidebarWidth,
            y: appCocoaFrame.origin.y,
            width: appCocoaFrame.width + sidebarWidth,
            height: appCocoaFrame.height
        )
    }
}
