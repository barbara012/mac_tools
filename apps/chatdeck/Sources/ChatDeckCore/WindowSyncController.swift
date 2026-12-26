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
        interruptSettleDragThreshold: CGFloat = 5.0,
        idleExternalPersistDebounce: TimeInterval = 0.14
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
    public var lastSampledAppFrame: CGRect?
    public var lastSampleChangedAt: TimeInterval
    public var isAppSwitch: Bool
    /// True while waiting for an async unhide/attach before `mainWin` is even available.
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
/// Prevents bidirectional feedback loops (`sidebar <-> chat app` ping-pong) by guaranteeing that at any
/// moment exactly one authority owns `workspaceFrame` and by tracking baseline app movement instead of
/// blindly snapping ChatDeck back to stale or lagging external window frames.
public final class WindowSyncController {
    public let config: WindowSyncConfig

    public private(set) var workspaceFrame: CGRect
    public var sidebarWidth: CGFloat
    public private(set) var mode: WindowDriveMode = .idle
    public private(set) var generation: UInt64 = 0

    /// Last actual frame observed on own windows immediately after a programmatic update.
    /// Used to reject deferred/async AppKit `windowDidMove`/`windowDidResize` echoes.
    public private(set) var lastProgrammaticSidebarFrame: CGRect?
    public private(set) var lastProgrammaticStageFrame: CGRect?

    /// Last settled/observed frame of the active chat app. In `.idle`, ChatDeck only follows the chat app
    /// when its live WindowServer bounds actually CHANGE relative to this baseline.
    public private(set) var lastObservedAppFrame: CGRect?

    public private(set) var isPointerDownInOwnWindow: Bool = false

    private struct PendingAppDragAnchor {
        let startMouse: CGPoint
        let startAppFrame: CGRect
        let startedAt: TimeInterval
    }

    private var pendingAppDragAnchor: PendingAppDragAnchor?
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
            // If the app didn't move away from its old position (or moved farther away), NEVER snap ChatDeck back!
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

    public func noteProgrammaticOwnWindowFrames(sidebarActual: CGRect?, stageActual: CGRect?) {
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

    public func resetToIdle(observedAppFrame: CGRect? = nil) {
        mode = .idle
        pendingAppDragAnchor = nil
        isPointerDownInOwnWindow = false
        needsPersistAfterIdleMove = false
        if let observedAppFrame {
            lastObservedAppFrame = observedAppFrame
        }
    }

    // MARK: - Shell-Initiated Operations (Sidebar / Stage / Switch / Maximize / Reset)

    /// Called on `mouseDown` inside ChatDeck's own windows or `windowWillStartLiveResize`.
    public func beginOwnWindowInteraction(
        isLiveResize: Bool,
        isStageWindow: Bool = false,
        currentAppFrame: CGRect?,
        now: TimeInterval
    ) -> [WindowSyncAction] {
        isPointerDownInOwnWindow = true
        pendingAppDragAnchor = nil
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
        isMouseDown: Bool,
        isInLiveResize: Bool,
        currentAppFrame: CGRect?,
        now: TimeInterval
    ) -> [WindowSyncAction] {
        // Gate 1: Never allow sidebar callbacks to fight an active chat-app drag.
        if case .followingApp = mode {
            return []
        }

        // Gate 2: Reject deferred/async echoes of our own programmatic frame updates.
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

        let userDriving = isMouseDown || isInLiveResize || isPointerDownInOwnWindow

        // Gate 3: While settling a programmatic move/switch, unsolicited non-user windowDidMove notifications
        // (e.g. display/Space adjustments) must not overwrite or restart the move.
        if case .settlingShell = mode, !userDriving {
            return []
        }

        // Valid sidebar move/resize!
        lastProgrammaticSidebarFrame = nil
        pendingAppDragAnchor = nil
        needsPersistAfterIdleMove = false

        let newHeight = max(config.minimumHeight, newSidebarFrame.height)
        workspaceFrame = CGRect(
            x: newSidebarFrame.origin.x,
            y: newSidebarFrame.origin.y,
            width: workspaceFrame.width,
            height: newHeight
        )

        if userDriving {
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
        } else {
            // Non-interactive move while idle (e.g. external window manager moved ChatDeck sidebar).
            return enterSettlingShell(
                preMoveAppFrame: currentAppFrame ?? lastObservedAppFrame,
                isAppSwitch: false,
                awaitingWindowAttach: false,
                updateSidebar: false,
                updateStage: true,
                initialPush: true,
                now: now
            )
        }
    }

    /// Called when `StageWindowController` receives `windowDidMove` or `windowDidResize`.
    public func handleStageFrameChanged(
        _ newStageFrame: CGRect,
        isMouseDown: Bool,
        isInLiveResize: Bool,
        now: TimeInterval
    ) -> [WindowSyncAction] {
        if case .followingApp = mode {
            return []
        }
        if Self.frameDelta(newStageFrame, contentFrame) <= config.echoTolerance {
            return []
        }
        if let prog = lastProgrammaticStageFrame,
           Self.frameDelta(newStageFrame, prog) <= config.echoTolerance {
            return []
        }

        let userDriving = isMouseDown || isInLiveResize || isPointerDownInOwnWindow
        if case .settlingShell = mode, !userDriving {
            return []
        }

        lastProgrammaticStageFrame = nil
        pendingAppDragAnchor = nil
        needsPersistAfterIdleMove = false

        let clampedW = max(config.minimumContentWidth, newStageFrame.width)
        let clampedH = max(config.minimumHeight, newStageFrame.height)
        workspaceFrame = CGRect(
            x: newStageFrame.origin.x - sidebarWidth,
            y: newStageFrame.origin.y,
            width: sidebarWidth + clampedW,
            height: clampedH
        )

        if userDriving {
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
        } else {
            mode = .idle
            return [
                .applyOwnWindows(
                    workspaceFrame: workspaceFrame,
                    sidebarFrame: sidebarFrame,
                    contentFrame: contentFrame,
                    updateSidebar: true,
                    updateStage: false
                ),
                .schedulePersistWorkspace(workspaceFrame: workspaceFrame, contentFrame: contentFrame)
            ]
        }
    }

    /// Called when an own-window drag or live resize finishes (`mouseUp` or `windowDidEndLiveResize`).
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
        pendingAppDragAnchor = nil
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
        pendingAppDragAnchor = nil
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

    // MARK: - External Pointer Events (Chat App Drag / Resize)

    /// Records a pointer-down outside ChatDeck's own windows.
    /// Crucially, a mere click inside the chat app NEVER cancels `.settlingShell` — only an actual drag
    /// that moves/resizes the chat app will transition to `.followingApp`.
    public func handlePointerDownOutsideOwnWindows(
        at mousePoint: CGPoint,
        activeAppLiveFrame: CGRect?,
        isActiveAppResizable: Bool,
        now: TimeInterval
    ) {
        isPointerDownInOwnWindow = false
        guard isActiveAppResizable, let appFrame = activeAppLiveFrame else {
            pendingAppDragAnchor = nil
            return
        }

        let hitRect = appFrame.insetBy(dx: -24, dy: -24)
        if hitRect.contains(mousePoint) {
            pendingAppDragAnchor = PendingAppDragAnchor(
                startMouse: mousePoint,
                startAppFrame: appFrame,
                startedAt: now
            )
        } else {
            pendingAppDragAnchor = nil
        }
    }

    public func handlePointerDraggedOutsideOwnWindows(
        at mousePoint: CGPoint,
        activeAppLiveFrame: CGRect?,
        isActiveAppResizable: Bool,
        now: TimeInterval
    ) -> [WindowSyncAction] {
        guard !isPointerDownInOwnWindow else { return [] }
        if case .draggingShell = mode { return [] }
        guard isActiveAppResizable, let liveFrame = activeAppLiveFrame else { return [] }

        switch mode {
        case .followingApp:
            return stepFollowingApp(mousePoint: mousePoint, liveFrame: liveFrame)

        case .settlingShell(let settle):
            // Only interrupt an active settle if the user clicked on the chat app, dragged past threshold,
            // AND the chat app actually moved in lockstep with the cursor (or resized)!
            guard !settle.awaitingWindowAttach, let anchor = pendingAppDragAnchor else {
                return []
            }
            let mouseDX = mousePoint.x - anchor.startMouse.x
            let mouseDY = mousePoint.y - anchor.startMouse.y
            let mouseDist = hypot(mouseDX, mouseDY)
            guard mouseDist >= config.interruptSettleDragThreshold else { return [] }

            let resized = abs(liveFrame.width - anchor.startAppFrame.width) > 1.0
                || abs(liveFrame.height - anchor.startAppFrame.height) > 1.0
            let winDX = liveFrame.origin.x - anchor.startAppFrame.origin.x
            let winDY = liveFrame.origin.y - anchor.startAppFrame.origin.y
            let tracksCursor = (abs(winDX) > 1.0 || abs(winDY) > 1.0)
                && abs(winDX - mouseDX) < 12.0
                && abs(winDY - mouseDY) < 12.0

            guard resized || tracksCursor else { return [] }

            return promoteToFollowingApp(
                startMouse: anchor.startMouse,
                startAppFrame: anchor.startAppFrame,
                currentMouse: mousePoint,
                liveFrame: liveFrame,
                cancelPushes: true
            )

        case .idle:
            if let anchor = pendingAppDragAnchor {
                if Self.frameDelta(liveFrame, anchor.startAppFrame) >= config.movementEpsilon {
                    return promoteToFollowingApp(
                        startMouse: anchor.startMouse,
                        startAppFrame: anchor.startAppFrame,
                        currentMouse: mousePoint,
                        liveFrame: liveFrame,
                        cancelPushes: false
                    )
                }
                return []
            }

            // Fallback for 3-finger trackpad drags that start without a mouseDown:
            // requires cursor near the active chat app AND actual window movement from baseline.
            if let baseline = lastObservedAppFrame,
               liveFrame.insetBy(dx: -24, dy: -24).contains(mousePoint),
               Self.frameDelta(liveFrame, baseline) >= config.movementEpsilon {
                return promoteToFollowingApp(
                    startMouse: mousePoint,
                    startAppFrame: baseline,
                    currentMouse: mousePoint,
                    liveFrame: liveFrame,
                    cancelPushes: false
                )
            }
            return []

        case .draggingShell:
            return []
        }
    }

    public func handlePointerUp(
        activeAppLiveFrame: CGRect?,
        hasActiveNativeWindow: Bool,
        now: TimeInterval
    ) -> [WindowSyncAction] {
        isPointerDownInOwnWindow = false
        pendingAppDragAnchor = nil

        switch mode {
        case .draggingShell:
            return endOwnWindowInteraction(hasActiveNativeWindow: hasActiveNativeWindow, now: now)

        case .followingApp(let follow):
            return finishFollowingApp(follow: follow, liveFrame: activeAppLiveFrame)

        case .settlingShell, .idle:
            return []
        }
    }

    // MARK: - VSYNC Tick & AXObserver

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
            // Fallback end-of-drag detection if AppKit's private window-drag loop swallowed leftMouseUp:
            // `isMouseDown` comes directly from live hardware `NSEvent.pressedMouseButtons`, so when it is
            // false and the sidebar has stopped moving, the drag has definitively ended.
            if !isMouseDown && !isOwnWindowInLiveResize
                && (now - drag.lastShellMoveAt) >= config.shellDragEndFallbackDelay {
                return endOwnWindowInteraction(hasActiveNativeWindow: hasActiveNativeWindow, now: now)
            }
            return []

        case .settlingShell(var settle):
            if settle.awaitingWindowAttach {
                if now >= settle.deadline {
                    mode = .idle
                }
                return []
            }

            // Non-resizable dialog (e.g. QR login): wait for push idle + min hold, then release cleanly.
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

            // Wait patiently while background AXFramePusher is still executing IPC!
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

            // Track whether target app frame is still changing or has come to rest.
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
                    mode = .idle
                    return [.schedulePersistWorkspace(workspaceFrame: workspaceFrame, contentFrame: contentFrame)]
                }
                return []
            }

            // Not yet converged (or app bounced away during stability hold — reset convergedSince!).
            settle.convergedSince = nil

            if now < settle.deadline {
                var actions: [WindowSyncAction] = []
                if (now - settle.lastPushAt) >= config.settleRetryInterval
                    && settle.retryCount < config.maxSettleRetries {
                    settle.retryCount += 1
                    settle.lastPushAt = now
                    // On retry #2, if the app hasn't moved at all from preMoveAppFrame, refresh AX handle in case it went stale.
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
                // Keep user's workspaceFrame untouched and baseline lastObservedAppFrame so idle won't snap back!
                return [.schedulePersistWorkspace(workspaceFrame: workspaceFrame, contentFrame: contentFrame)]
            }

        case .followingApp(let follow):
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

            // Check if a pending pointer-down on the active app has turned into an actual move/resize.
            if isMouseDown, let anchor = pendingAppDragAnchor,
               Self.frameDelta(liveFrame, anchor.startAppFrame) >= config.movementEpsilon {
                return promoteToFollowingApp(
                    startMouse: anchor.startMouse,
                    startAppFrame: anchor.startAppFrame,
                    currentMouse: currentMouseLocation,
                    liveFrame: liveFrame,
                    cancelPushes: false
                )
            }

            guard let baseline = lastObservedAppFrame else {
                lastObservedAppFrame = liveFrame
                return []
            }

            // Only follow when the external app ACTUALLY MOVED OR RESIZED relative to its baseline!
            if Self.frameDelta(liveFrame, baseline) >= config.movementEpsilon {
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
    /// Silenced in `.draggingShell`, `.settlingShell`, and `.followingApp` so it NEVER fights shell moves
    /// or predictive cursor-locked drags.
    public func handleAXExternalAppMoved(
        liveFrame: CGRect?,
        isActiveAppResizable: Bool,
        now: TimeInterval
    ) -> [WindowSyncAction] {
        guard case .idle = mode, isActiveAppResizable, let liveFrame else { return [] }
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
        cancelPushes: Bool
    ) -> [WindowSyncAction] {
        generation &+= 1
        needsPersistAfterIdleMove = false
        mode = .followingApp(AppFollowState(
            generation: generation,
            dragStartMouse: startMouse,
            dragStartAppFrame: startAppFrame,
            lockedGrabOffset: nil,
            didMove: false
        ))
        var actions: [WindowSyncAction] = cancelPushes ? [.cancelAppPushes] : []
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

        guard didChange else { return [] }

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
                if abs(winDX - mouseDX) < config.titlebarLockMatchTolerance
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
            }
        }

        if follow.didMove {
            actions.append(.schedulePersistWorkspace(workspaceFrame: workspaceFrame, contentFrame: contentFrame))
        }
        return actions
    }

    private func applyIdleExternalAppMove(liveFrame: CGRect, now: TimeInterval) -> [WindowSyncAction] {
        lastObservedAppFrame = liveFrame
        guard let proposed = workspaceFrameFromAppFrame(liveFrame),
              Self.frameDelta(proposed, workspaceFrame) >= 0.25 else {
            return []
        }

        workspaceFrame = proposed
        lastIdleExternalMoveAt = now
        needsPersistAfterIdleMove = true
        return [
            .hideStackedAppsIfNeeded,
            .applyOwnWindows(
                workspaceFrame: workspaceFrame,
                sidebarFrame: sidebarFrame,
                contentFrame: contentFrame,
                updateSidebar: true,
                updateStage: true
            )
        ]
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
