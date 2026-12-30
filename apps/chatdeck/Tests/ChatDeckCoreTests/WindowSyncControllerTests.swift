import ChatDeckCore
import CoreGraphics
import Foundation
import XCTest

final class WindowSyncControllerTests: XCTestCase {
    private let sidebarWidth: CGFloat = 72
    private let initialWorkspace = CGRect(x: 100, y: 100, width: 1072, height: 700)
    private var initialContent: CGRect {
        CGRect(x: 172, y: 100, width: 1000, height: 700)
    }

    private func makeController() -> WindowSyncController {
        let controller = WindowSyncController(
            workspaceFrame: initialWorkspace,
            sidebarWidth: sidebarWidth
        )
        controller.noteObservedAppBaseline(initialContent)
        return controller
    }

    // MARK: - 1. Sidebar Drag With Slow/Lagging Target App Must Never Snap Back to Old Position

    func testSidebarDragWithSlowLaggingTargetAppNeverFlickersBackToOldPosition() {
        let controller = makeController()
        var t: TimeInterval = 100.0

        // User presses down on sidebar and drags from x=100 to x=500
        _ = controller.beginOwnWindowInteraction(isLiveResize: false, currentAppFrame: initialContent, now: t)

        let movedSidebar = CGRect(x: 500, y: 240, width: sidebarWidth, height: 700)
        let expectedNewWorkspace = CGRect(x: 500, y: 240, width: 1072, height: 700)
        let expectedNewContent = CGRect(x: 572, y: 240, width: 1000, height: 700)

        t += 0.02
        let dragActions = controller.handleSidebarFrameChanged(
            movedSidebar,
            isResize: false,
            isInLiveResize: false,
            currentAppFrame: initialContent,
            now: t
        )
        XCTAssertEqual(controller.workspaceFrame, expectedNewWorkspace)
        XCTAssertTrue(dragActions.contains { action in
            if case .pushActiveApp(_, let rect, _, _) = action { return rect == expectedNewContent }
            return false
        })

        // Even while dragging, VSYNC and AXObserver still read the OLD app frame (172, 100)
        for _ in 0..<15 {
            t += 0.008
            let actions = controller.tickVSync(
                now: t,
                activeAppLiveFrame: initialContent,
                isActiveAppResizable: true,
                hasActiveNativeWindow: true,
                isAXPusherIdle: false,
                isMouseDown: true,
                isOwnWindowInLiveResize: false,
                currentMouseLocation: CGPoint(x: 530, y: 400)
            )
            XCTAssertTrue(actions.isEmpty)
            XCTAssertEqual(controller.workspaceFrame, expectedNewWorkspace)

            let axActions = controller.handleAXExternalAppMoved(
                liveFrame: initialContent,
                isActiveAppResizable: true,
                now: t
            )
            XCTAssertTrue(axActions.isEmpty)
        }

        // User releases mouse at NEW position (500, 240)
        t += 0.01
        let upActions = controller.endOwnWindowInteraction(
            hasActiveNativeWindow: true,
            now: t
        )
        XCTAssertTrue(upActions.contains { action in
            if case .pushActiveApp(_, let rect, true, true) = action { return rect == expectedNewContent }
            return false
        })

        // Target app takes 350ms to move (first AX pusher busy for 180ms, then still at OLD position, then arrives!)
        for _ in 0..<22 {
            t += 0.008
            let actions = controller.tickVSync(
                now: t,
                activeAppLiveFrame: initialContent,
                isActiveAppResizable: true,
                hasActiveNativeWindow: true,
                isAXPusherIdle: false,
                isMouseDown: false,
                isOwnWindowInLiveResize: false,
                currentMouseLocation: CGPoint(x: 530, y: 400)
            )
            XCTAssertTrue(actions.isEmpty)
            XCTAssertEqual(controller.workspaceFrame, expectedNewWorkspace, "Workspace snapped back while AX pusher was busy!")
        }

        // AX pusher finishes, but WindowServer still reports old/intermediate frame for another 160ms -> retries, NEVER snaps back!
        var retried = false
        for _ in 0..<20 {
            t += 0.008
            let actions = controller.tickVSync(
                now: t,
                activeAppLiveFrame: CGRect(x: 320, y: 170, width: 1000, height: 700),
                isActiveAppResizable: true,
                hasActiveNativeWindow: true,
                isAXPusherIdle: true,
                isMouseDown: false,
                isOwnWindowInLiveResize: false,
                currentMouseLocation: CGPoint(x: 530, y: 400)
            )
            if actions.contains(where: { if case .pushActiveApp = $0 { return true }; return false }) {
                retried = true
            }
            XCTAssertEqual(controller.workspaceFrame, expectedNewWorkspace, "Workspace jumped back to intermediate/old frame!")
        }
        XCTAssertTrue(retried, "Should retry pushing target content frame while not yet converged")

        // Target app finally arrives at expectedNewContent and stays stable for dragSettleStableHold (0.06s)
        var persisted = false
        for _ in 0..<12 {
            t += 0.008
            let actions = controller.tickVSync(
                now: t,
                activeAppLiveFrame: expectedNewContent,
                isActiveAppResizable: true,
                hasActiveNativeWindow: true,
                isAXPusherIdle: true,
                isMouseDown: false,
                isOwnWindowInLiveResize: false,
                currentMouseLocation: CGPoint(x: 530, y: 400)
            )
            if actions.contains(where: { if case .schedulePersistWorkspace = $0 { return true }; return false }) {
                persisted = true
            }
            XCTAssertEqual(controller.workspaceFrame, expectedNewWorkspace)
        }
        XCTAssertTrue(persisted)
        XCTAssertEqual(controller.mode, .idle)
        XCTAssertEqual(controller.lastObservedAppFrame, expectedNewContent)
    }

    // MARK: - 2. Clicking Inside Chat App Right After Moving ChatDeck Must NOT Cancel Settle

    func testClickingChatAppRightAfterMovingSidebarDoesNotSnapBack() {
        let controller = makeController()
        var t: TimeInterval = 200.0

        _ = controller.beginOwnWindowInteraction(isLiveResize: false, currentAppFrame: initialContent, now: t)
        let newSidebar = CGRect(x: 420, y: 180, width: sidebarWidth, height: 700)
        let expectedWorkspace = CGRect(x: 420, y: 180, width: 1072, height: 700)
        let expectedContent = CGRect(x: 492, y: 180, width: 1000, height: 700)

        t += 0.02
        _ = controller.handleSidebarFrameChanged(
            newSidebar,
            isResize: false,
            isInLiveResize: false,
            currentAppFrame: initialContent,
            now: t
        )
        t += 0.02
        _ = controller.endOwnWindowInteraction(hasActiveNativeWindow: true, now: t)

        // 30ms later, user clicks inside the chat app to type (before app finishes moving to new position!)
        t += 0.03
        // VSYNC ticks while mouse is pressed inside chat app (no drag) and app is still at initialContent ->
        // must stay in settlingShell, NEVER snap back!
        for _ in 0..<4 {
            t += 0.01
            _ = controller.tickVSync(
                now: t,
                activeAppLiveFrame: initialContent,
                isActiveAppResizable: true,
                hasActiveNativeWindow: true,
                isAXPusherIdle: true,
                isMouseDown: true,
                isOwnWindowInLiveResize: false,
                currentMouseLocation: CGPoint(x: 600, y: 400)
            )
            XCTAssertEqual(controller.workspaceFrame, expectedWorkspace)
        }
        if case .settlingShell = controller.mode {
            // Expected!
        } else {
            XCTFail("Expected .settlingShell to remain active after a simple click inside chat app, got \(controller.mode)")
        }

        // App arrives at expectedContent
        for _ in 0..<10 {
            t += 0.01
            _ = controller.tickVSync(
                now: t,
                activeAppLiveFrame: expectedContent,
                isActiveAppResizable: true,
                hasActiveNativeWindow: true,
                isAXPusherIdle: true,
                isMouseDown: false,
                isOwnWindowInLiveResize: false,
                currentMouseLocation: CGPoint(x: 600, y: 400)
            )
        }
        XCTAssertEqual(controller.mode, .idle)
        XCTAssertEqual(controller.workspaceFrame, expectedWorkspace)
    }

    // MARK: - 3. Deferred windowDidMove Echo Must Never Cause Feedback Loop

    func testDeferredWindowDidMoveEchoIsRejectedDuringAndAfterAppDrag() {
        let controller = makeController()
        var t: TimeInterval = 300.0

        // User drags chat app from (172, 100) to (272, 150) — hardware mouse down outside own windows.
        let movedApp1 = CGRect(x: 272, y: 150, width: 1000, height: 700)
        t += 0.01
        let actions1 = controller.tickVSync(
            now: t,
            activeAppLiveFrame: movedApp1,
            isActiveAppResizable: true,
            hasActiveNativeWindow: true,
            isAXPusherIdle: true,
            isMouseDown: true,
            isOwnWindowInLiveResize: false,
            currentMouseLocation: CGPoint(x: 500, y: 830)
        )
        XCTAssertTrue(actions1.contains(where: { if case .applyOwnWindows = $0 { return true }; return false }))
        if case .followingApp = controller.mode {
            // Expected!
        } else {
            XCTFail("Expected VSYNC to promote directly into .followingApp, got \(controller.mode)")
        }

        // Simulate AppKit applying programmatic frame with 0.5pt rounding
        controller.noteProgrammaticOwnWindowFrames(
            sidebarActual: CGRect(x: 200.5, y: 150.0, width: sidebarWidth, height: 700),
            stageActual: nil
        )

        // Deferred windowDidMove arrives mid-drag with stale frame -> MUST be ignored (no pushActiveApp!)
        let echoMidDrag = controller.handleSidebarFrameChanged(
            CGRect(x: 100, y: 100, width: sidebarWidth, height: 700),
            isResize: false,
            isInLiveResize: false,
            currentAppFrame: movedApp1,
            now: t + 0.002
        )
        XCTAssertTrue(echoMidDrag.isEmpty, "windowDidMove echo during followingApp must NEVER push back to chat app!")

        // User finishes drag at (372, 200) and releases mouse
        let movedApp2 = CGRect(x: 372, y: 200, width: 1000, height: 700)
        t += 0.02
        let upActions = controller.tickVSync(
            now: t,
            activeAppLiveFrame: movedApp2,
            isActiveAppResizable: true,
            hasActiveNativeWindow: true,
            isAXPusherIdle: true,
            isMouseDown: false,
            isOwnWindowInLiveResize: false,
            currentMouseLocation: CGPoint(x: 600, y: 880)
        )
        XCTAssertTrue(upActions.contains(where: { if case .applyOwnWindows = $0 { return true }; return false }))
        XCTAssertTrue(upActions.contains(where: { if case .schedulePersistWorkspace = $0 { return true }; return false }))
        controller.noteProgrammaticOwnWindowFrames(
            sidebarActual: CGRect(x: 300.0, y: 200.5, width: sidebarWidth, height: 700),
            stageActual: nil
        )

        // Deferred windowDidMove arrives AFTER mouseUp matching actual programmatic frame (within 1.5pt echoTolerance)
        let echoAfterUp = controller.handleSidebarFrameChanged(
            CGRect(x: 300.0, y: 200.5, width: sidebarWidth, height: 700),
            isResize: false,
            isInLiveResize: false,
            currentAppFrame: movedApp2,
            now: t + 0.01
        )
        XCTAssertTrue(echoAfterUp.isEmpty, "Post-update programmatic rounding echo must be suppressed!")
        XCTAssertEqual(controller.mode, .idle)
    }

    // MARK: - 4. Fast Cursor Escape Outside Sidebar During Drag Must Not Hijack Into App-Follow

    func testFastCursorEscapeOutsideSidebarDoesNotStartFollowingApp() {
        let controller = makeController()
        var t: TimeInterval = 400.0

        _ = controller.beginOwnWindowInteraction(isLiveResize: false, currentAppFrame: initialContent, now: t)
        let draggedSidebar = CGRect(x: 260, y: 120, width: sidebarWidth, height: 700)
        t += 0.01
        _ = controller.handleSidebarFrameChanged(
            draggedSidebar,
            isResize: false,
            isInLiveResize: false,
            currentAppFrame: initialContent,
            now: t
        )

        // Cursor temporarily moves over the chat app area while dragging the narrow 72px sidebar fast!
        t += 0.01
        let actions = controller.tickVSync(
            now: t,
            activeAppLiveFrame: initialContent,
            isActiveAppResizable: true,
            hasActiveNativeWindow: true,
            isAXPusherIdle: false,
            isMouseDown: true,
            isOwnWindowInLiveResize: false,
            currentMouseLocation: CGPoint(x: 450, y: 400)
        )
        XCTAssertTrue(actions.isEmpty)
        if case .draggingShell = controller.mode {
            // Expected!
        } else {
            XCTFail("Fast sidebar drag must stay in .draggingShell, got \(controller.mode)")
        }
        XCTAssertEqual(controller.workspaceFrame.origin, CGPoint(x: 260, y: 120))
    }

    // MARK: - 5. App Switch Post-Unhide Bounce Back to Old Position Is Caught & Re-Pushed

    func testAppSwitchPostUnhideBounceIsRePushedInsteadOfYankingWorkspace() {
        let controller = makeController()
        var t: TimeInterval = 500.0

        // ChatDeck was already moved to new position (500, 200)
        let newWorkspace = CGRect(x: 500, y: 200, width: 1072, height: 700)
        let newContent = CGRect(x: 572, y: 200, width: 1000, height: 700)
        let oldAppPosition = CGRect(x: 172, y: 100, width: 1000, height: 700)

        controller.setWorkspaceFrameDirectly(newWorkspace)

        // Switch to another app (e.g. Qt WeChat 4.x)
        _ = controller.beginPendingAppAttach(now: t)
        t += 0.35 // Unhide took 350ms (would have expired old 300ms shellDrivingUntil!)

        _ = controller.beginProgrammaticShellMove(
            newWorkspaceFrame: nil,
            preMoveAppFrame: oldAppPosition,
            isAppSwitch: true,
            pushToActiveApp: true,
            initialPush: false,
            now: t
        )

        // Initially aligned at newContent for 50ms...
        for _ in 0..<5 {
            t += 0.01
            _ = controller.tickVSync(
                now: t,
                activeAppLiveFrame: newContent,
                isActiveAppResizable: true,
                hasActiveNativeWindow: true,
                isAXPusherIdle: true,
                isMouseDown: false,
                isOwnWindowInLiveResize: false,
                currentMouseLocation: .zero
            )
        }
        // Still holding during switchSettleStableHold (0.22s)!
        if case .settlingShell = controller.mode { } else {
            XCTFail("Expected switch settle stability hold to still be active")
        }

        // At +90ms, Qt WeChat suddenly bounces back to its cached OLD position!
        t += 0.04
        let bounceActions = controller.tickVSync(
            now: t,
            activeAppLiveFrame: oldAppPosition,
            isActiveAppResizable: true,
            hasActiveNativeWindow: true,
            isAXPusherIdle: true,
            isMouseDown: false,
            isOwnWindowInLiveResize: false,
            currentMouseLocation: .zero
        )
        // Must re-push newContent and NEVER pull workspaceFrame back to oldAppPosition!
        XCTAssertEqual(controller.workspaceFrame, newWorkspace)
        XCTAssertTrue(bounceActions.contains { action in
            if case .pushActiveApp(_, let rect, true, true) = action { return rect == newContent }
            return false
        }, "Post-unhide bounce back to old position must trigger a re-push to newContent!")

        // App settles back to newContent and stays for 0.25s -> cleanly returns to .idle at newWorkspace
        for _ in 0..<30 {
            t += 0.01
            _ = controller.tickVSync(
                now: t,
                activeAppLiveFrame: newContent,
                isActiveAppResizable: true,
                hasActiveNativeWindow: true,
                isAXPusherIdle: true,
                isMouseDown: false,
                isOwnWindowInLiveResize: false,
                currentMouseLocation: .zero
            )
        }
        XCTAssertEqual(controller.mode, .idle)
        XCTAssertEqual(controller.workspaceFrame, newWorkspace)
    }

    // MARK: - 6. Unresponsive / Stuck Target App Never Teleports ChatDeck Back to Old Position

    func testStuckTargetAppDoesNotTeleportWorkspaceBackToOldPosition() {
        let controller = makeController()
        var t: TimeInterval = 600.0

        _ = controller.beginOwnWindowInteraction(isLiveResize: false, currentAppFrame: initialContent, now: t)
        let newSidebar = CGRect(x: 600, y: 250, width: sidebarWidth, height: 700)
        let expectedWorkspace = CGRect(x: 600, y: 250, width: 1072, height: 700)

        t += 0.02
        _ = controller.handleSidebarFrameChanged(
            newSidebar,
            isResize: false,
            isInLiveResize: false,
            currentAppFrame: initialContent,
            now: t
        )
        t += 0.02
        _ = controller.endOwnWindowInteraction(hasActiveNativeWindow: true, now: t)

        // Target app refuses to move (stays stuck at initialContent across entire 0.90s settle timeout)
        var refreshedHandle = false
        for _ in 0..<125 {
            t += 0.01
            let actions = controller.tickVSync(
                now: t,
                activeAppLiveFrame: initialContent,
                isActiveAppResizable: true,
                hasActiveNativeWindow: true,
                isAXPusherIdle: true,
                isMouseDown: false,
                isOwnWindowInLiveResize: false,
                currentMouseLocation: .zero
            )
            if actions.contains(where: { if case .refreshActiveAppHandle = $0 { return true }; return false }) {
                refreshedHandle = true
            }
            XCTAssertEqual(controller.workspaceFrame, expectedWorkspace, "Stuck app must NEVER yank workspace back to old position!")
        }

        XCTAssertTrue(refreshedHandle, "Should attempt refreshing AX handle when app hasn't moved at all")
        XCTAssertEqual(controller.mode, .idle)
        XCTAssertEqual(controller.workspaceFrame, expectedWorkspace)
        XCTAssertEqual(controller.lastObservedAppFrame, initialContent)

        // Subsequent idle ticks with the app STILL stationary at initialContent must NOT pull ChatDeck back!
        for _ in 0..<20 {
            t += 0.01
            let actions = controller.tickVSync(
                now: t,
                activeAppLiveFrame: initialContent,
                isActiveAppResizable: true,
                hasActiveNativeWindow: true,
                isAXPusherIdle: true,
                isMouseDown: false,
                isOwnWindowInLiveResize: false,
                currentMouseLocation: .zero
            )
            XCTAssertTrue(actions.isEmpty)
            XCTAssertEqual(controller.workspaceFrame, expectedWorkspace)
        }
    }

    // MARK: - 7. Target App Enforcing Minimum Size or Screen-Edge Clamp Adopts Cleanly ONCE

    func testTargetAppClampingNearScreenEdgeAdoptsCleanlyOnce() {
        let controller = makeController()
        var t: TimeInterval = 700.0

        _ = controller.beginOwnWindowInteraction(isLiveResize: false, currentAppFrame: initialContent, now: t)
        // User drags ChatDeck near the top menu bar (y=360)
        let newSidebar = CGRect(x: 400, y: 360, width: sidebarWidth, height: 700)
        t += 0.02
        _ = controller.handleSidebarFrameChanged(
            newSidebar,
            isResize: false,
            isInLiveResize: false,
            currentAppFrame: initialContent,
            now: t
        )
        t += 0.02
        _ = controller.endOwnWindowInteraction(hasActiveNativeWindow: true, now: t)

        // Target app moves to x=472, but macOS clamps y=340 (20pt below menu bar)
        let clampedAppFrame = CGRect(x: 472, y: 340, width: 1000, height: 700)
        var adoptedOnce = 0
        for _ in 0..<125 {
            t += 0.01
            let actions = controller.tickVSync(
                now: t,
                activeAppLiveFrame: clampedAppFrame,
                isActiveAppResizable: true,
                hasActiveNativeWindow: true,
                isAXPusherIdle: true,
                isMouseDown: false,
                isOwnWindowInLiveResize: false,
                currentMouseLocation: .zero
            )
            if actions.contains(where: { if case .applyOwnWindows = $0 { return true }; return false }) {
                adoptedOnce += 1
            }
        }

        XCTAssertEqual(adoptedOnce, 1, "Clamped frame should be adopted cleanly ONCE")
        XCTAssertEqual(controller.mode, .idle)
        XCTAssertEqual(controller.workspaceFrame, CGRect(x: 400, y: 340, width: 1072, height: 700))
    }

    // MARK: - 8. Idle External Window Manager Move (e.g. Rectangle / macOS Tile) Still Follows Immediately

    func testIdleWindowManagerSnapFollowsImmediately() {
        let controller = makeController()
        var t: TimeInterval = 800.0

        // App was snapped by a window manager to right half of screen
        let wmSnapped = CGRect(x: 720, y: 40, width: 720, height: 860)
        let actions = controller.tickVSync(
            now: t,
            activeAppLiveFrame: wmSnapped,
            isActiveAppResizable: true,
            hasActiveNativeWindow: true,
            isAXPusherIdle: true,
            isMouseDown: false,
            isOwnWindowInLiveResize: false,
            currentMouseLocation: .zero
        )

        XCTAssertEqual(controller.workspaceFrame, CGRect(x: 648, y: 40, width: 792, height: 860))
        XCTAssertTrue(actions.contains(where: { if case .applyOwnWindows = $0 { return true }; return false }))

        // After idle debounce (0.14s), persists cleanly
        t += 0.16
        let persistActions = controller.tickVSync(
            now: t,
            activeAppLiveFrame: wmSnapped,
            isActiveAppResizable: true,
            hasActiveNativeWindow: true,
            isAXPusherIdle: true,
            isMouseDown: false,
            isOwnWindowInLiveResize: false,
            currentMouseLocation: .zero
        )
        XCTAssertTrue(persistActions.contains(where: { if case .schedulePersistWorkspace = $0 { return true }; return false }))
    }

    // MARK: - 9. Fallback End-of-Drag Detection When AppKit Swallows mouseUp

    func testFallbackDragEndWhenMouseUpSwallowed() {
        let controller = makeController()
        var t: TimeInterval = 900.0

        _ = controller.beginOwnWindowInteraction(isLiveResize: false, currentAppFrame: initialContent, now: t)
        let newSidebar = CGRect(x: 340, y: 160, width: sidebarWidth, height: 700)
        let expectedContent = CGRect(x: 412, y: 160, width: 1000, height: 700)

        t += 0.01
        _ = controller.handleSidebarFrameChanged(
            newSidebar,
            isResize: false,
            isInLiveResize: false,
            currentAppFrame: initialContent,
            now: t
        )

        // Suppose localMouseMonitor/CGEventTap missed mouseUp completely (`isPointerDownInOwnWindow` is still true!),
        // and only live hardware `NSEvent.pressedMouseButtons` reports `isMouseDown == false`.
        XCTAssertTrue(controller.isPointerDownInOwnWindow)
        t += 0.08
        let actions = controller.tickVSync(
            now: t,
            activeAppLiveFrame: initialContent,
            isActiveAppResizable: true,
            hasActiveNativeWindow: true,
            isAXPusherIdle: true,
            isMouseDown: false,
            isOwnWindowInLiveResize: false,
            currentMouseLocation: .zero
        )

        XCTAssertFalse(controller.isPointerDownInOwnWindow)
        XCTAssertTrue(actions.contains { action in
            if case .pushActiveApp(_, let rect, true, true) = action { return rect == expectedContent }
            return false
        }, "Should transition to settlingShell and push final frame even when mouseUp was swallowed")
    }

    // MARK: - 10. Min-Size Clamping on App Switch Preserves New Top-Left Origin & Expands Size Once

    func testMinSizeClampOnAppSwitchAdoptsExpandedSizeAtNewOrigin() {
        let controller = WindowSyncController(
            workspaceFrame: CGRect(x: 500, y: 300, width: 672, height: 480),
            sidebarWidth: sidebarWidth
        )
        var t: TimeInterval = 1000.0
        let oldAppOrigin = CGRect(x: 100, y: 100, width: 700, height: 520)

        _ = controller.beginProgrammaticShellMove(
            newWorkspaceFrame: nil,
            preMoveAppFrame: oldAppOrigin,
            isAppSwitch: true,
            pushToActiveApp: true,
            initialPush: true,
            now: t
        )

        // Target content is x=572, y=300, w=600, h=480 (top-left AX corner: minX=572, maxY=780).
        // App accepts top-left (572, maxY=780) but clamps min width=700, height=520 -> cocoa y = 780 - 520 = 260!
        let minSizeClamped = CGRect(x: 572, y: 260, width: 700, height: 520)
        for _ in 0..<125 {
            t += 0.01
            _ = controller.tickVSync(
                now: t,
                activeAppLiveFrame: minSizeClamped,
                isActiveAppResizable: true,
                hasActiveNativeWindow: true,
                isAXPusherIdle: true,
                isMouseDown: false,
                isOwnWindowInLiveResize: false,
                currentMouseLocation: .zero
            )
        }

        XCTAssertEqual(controller.mode, .idle)
        XCTAssertEqual(controller.workspaceFrame, CGRect(x: 500, y: 260, width: 772, height: 520))
    }

    // MARK: - 11. Active Chat App Drag Immediately Interrupts Settling Shell Smoothly

    func testRealChatAppDragCanInterruptSettlingShell() {
        let controller = makeController()
        var t: TimeInterval = 1100.0

        _ = controller.beginProgrammaticShellMove(
            newWorkspaceFrame: CGRect(x: 300, y: 200, width: 1072, height: 700),
            preMoveAppFrame: initialContent,
            isAppSwitch: false,
            pushToActiveApp: true,
            initialPush: true,
            now: t
        )
        let settledApp = CGRect(x: 372, y: 200, width: 1000, height: 700)

        // User immediately grabs chat app titlebar at (500, 880) — first tick starts drag probe
        t += 0.02
        _ = controller.tickVSync(
            now: t,
            activeAppLiveFrame: settledApp,
            isActiveAppResizable: true,
            hasActiveNativeWindow: true,
            isAXPusherIdle: true,
            isMouseDown: true,
            isOwnWindowInLiveResize: false,
            currentMouseLocation: CGPoint(x: 500, y: 880)
        )
        // Next tick cursor drags (+80, -40) and chat window tracks cursor -> interrupts settle!
        t += 0.01
        let draggedApp = CGRect(x: 452, y: 160, width: 1000, height: 700)
        let actions = controller.tickVSync(
            now: t,
            activeAppLiveFrame: draggedApp,
            isActiveAppResizable: true,
            hasActiveNativeWindow: true,
            isAXPusherIdle: true,
            isMouseDown: true,
            isOwnWindowInLiveResize: false,
            currentMouseLocation: CGPoint(x: 580, y: 840)
        )

        XCTAssertTrue(actions.contains(.cancelAppPushes))
        if case .followingApp = controller.mode {
            // Expected!
        } else {
            XCTFail("Expected real drag of chat app to transition into .followingApp, got \(controller.mode)")
        }
        XCTAssertEqual(controller.workspaceFrame.origin, CGPoint(x: 380, y: 160))
    }

    // MARK: - 12. Cross-Display Drag Never Snaps Workspace Back to Previous Monitor

    func testCrossDisplayClampOnPreviousMonitorNeverYanksWorkspaceBack() {
        let controller = makeController()
        var t: TimeInterval = 1200.0

        _ = controller.beginOwnWindowInteraction(isLiveResize: false, currentAppFrame: initialContent, now: t)
        let secondScreenSidebar = CGRect(x: 200, y: 1120, width: sidebarWidth, height: 700)
        let expectedWorkspace = CGRect(x: 200, y: 1120, width: 1072, height: 700)

        t += 0.02
        _ = controller.handleSidebarFrameChanged(
            secondScreenSidebar,
            isResize: false,
            isInLiveResize: false,
            currentAppFrame: initialContent,
            now: t
        )
        t += 0.02
        _ = controller.endOwnWindowInteraction(hasActiveNativeWindow: true, now: t)

        // Target app got clamped near top edge of old screen (within 240pt of target, but on a DIFFERENT display!).
        let clampedOnOldScreen = CGRect(x: 272, y: 940, width: 1000, height: 700)
        for _ in 0..<130 {
            t += 0.01
            _ = controller.tickVSync(
                now: t,
                activeAppLiveFrame: clampedOnOldScreen,
                isActiveAppResizable: true,
                hasActiveNativeWindow: true,
                isAXPusherIdle: true,
                isMouseDown: false,
                isOwnWindowInLiveResize: false,
                currentMouseLocation: .zero,
                isActiveAppOnTargetDisplay: false
            )
            XCTAssertEqual(controller.workspaceFrame, expectedWorkspace, "Must NEVER snap ChatDeck back onto the previous display!")
        }
        XCTAssertEqual(controller.mode, .idle)
        XCTAssertEqual(controller.workspaceFrame, expectedWorkspace)

        // Even if the stranded app on the old screen jiggles by 2px due to Qt layout after settle ends,
        // ChatDeck must NOT teleport back to the old display!
        let jiggledOnOldScreen = CGRect(x: 274, y: 940, width: 1000, height: 700)
        t += 0.05
        let jiggleActions = controller.tickVSync(
            now: t,
            activeAppLiveFrame: jiggledOnOldScreen,
            isActiveAppResizable: true,
            hasActiveNativeWindow: true,
            isAXPusherIdle: true,
            isMouseDown: false,
            isOwnWindowInLiveResize: false,
            currentMouseLocation: .zero,
            isActiveAppOnTargetDisplay: false
        )
        XCTAssertTrue(jiggleActions.isEmpty)
        XCTAssertEqual(controller.workspaceFrame, expectedWorkspace)
    }

    // MARK: - 13. Cross-Monitor App Drag Ignores WindowServer Sidebar Clamping (No Yank-Back)

    func testCrossMonitorAppDragIgnoresWindowServerSidebarClampAndNeverYanksAppBack() {
        // Reproduce triple-monitor layout: primary display menu bar clamps SidebarPanel to y=227 while
        // user drags WeChat/Telegram/WeCom upward onto secondary display at y=1216.
        let screen0Workspace = CGRect(x: 246, y: 227, width: 1182, height: 722)
        let screen0App = CGRect(x: 318, y: 227, width: 1110, height: 722)
        let controller = WindowSyncController(workspaceFrame: screen0Workspace, sidebarWidth: sidebarWidth)
        controller.noteObservedAppBaseline(screen0App)
        var t: TimeInterval = 1300.0

        // Even BEFORE the first VSYNC tick, if WindowServer delivers an unarmed sidebar move while mouse is held
        // outside own windows (`isPointerDownInOwnWindow == false`), Gate 2 must ignore it completely!
        let earlyClamp = controller.handleSidebarFrameChanged(
            CGRect(x: 246, y: 210, width: sidebarWidth, height: 722),
            isResize: false,
            isInLiveResize: false,
            currentAppFrame: screen0App,
            now: t
        )
        XCTAssertTrue(earlyClamp.isEmpty)
        XCTAssertEqual(controller.mode, .idle)

        // User drags chat app across Screen 0 -> Screen 1 seam: y=227 -> 449 -> 982 -> 1216
        let midSeamApp = CGRect(x: 318, y: 449, width: 1110, height: 722)
        t += 0.01
        let promoteActions = controller.tickVSync(
            now: t,
            activeAppLiveFrame: midSeamApp,
            isActiveAppResizable: true,
            hasActiveNativeWindow: true,
            isAXPusherIdle: true,
            isMouseDown: true,
            isOwnWindowInLiveResize: false,
            currentMouseLocation: CGPoint(x: 650, y: 1150)
        )
        XCTAssertTrue(promoteActions.contains(where: { if case .applyOwnWindows = $0 { return true }; return false }))
        if case .followingApp = controller.mode {
            // Expected!
        } else {
            XCTFail("Expected .followingApp on cross-monitor app drag, got \(controller.mode)")
        }

        // macOS WindowServer asynchronously clamps `.titled` SidebarPanel back to y=227 at the menu bar!
        t += 0.008
        let clampDuringDrag = controller.handleSidebarFrameChanged(
            CGRect(x: 246, y: 227, width: sidebarWidth, height: 722),
            isResize: false,
            isInLiveResize: false,
            currentAppFrame: midSeamApp,
            now: t
        )
        XCTAssertTrue(clampDuringDrag.isEmpty, "WindowServer sidebar clamp during external app drag MUST be ignored!")
        XCTAssertEqual(controller.workspaceFrame.origin.y, 449)

        // User completes drag onto upper monitor at y=1216 and releases mouse
        let upperScreenApp = CGRect(x: 318, y: 1216, width: 1110, height: 722)
        t += 0.016
        _ = controller.tickVSync(
            now: t,
            activeAppLiveFrame: upperScreenApp,
            isActiveAppResizable: true,
            hasActiveNativeWindow: true,
            isAXPusherIdle: true,
            isMouseDown: true,
            isOwnWindowInLiveResize: false,
            currentMouseLocation: CGPoint(x: 650, y: 1917)
        )
        XCTAssertEqual(controller.workspaceFrame, CGRect(x: 246, y: 1216, width: 1182, height: 722))

        // Mouse release on upper monitor -> emits final applyOwnWindows & persist, returns to .idle
        t += 0.016
        let dropActions = controller.tickVSync(
            now: t,
            activeAppLiveFrame: upperScreenApp,
            isActiveAppResizable: true,
            hasActiveNativeWindow: true,
            isAXPusherIdle: true,
            isMouseDown: false,
            isOwnWindowInLiveResize: false,
            currentMouseLocation: CGPoint(x: 650, y: 1917)
        )
        XCTAssertEqual(controller.mode, .idle)
        XCTAssertTrue(dropActions.contains(where: { if case .applyOwnWindows = $0 { return true }; return false }))
        XCTAssertTrue(dropActions.contains(where: { if case .schedulePersistWorkspace = $0 { return true }; return false }))

        controller.noteProgrammaticOwnWindowFrames(
            sidebarActual: CGRect(x: 246, y: 1216, width: sidebarWidth, height: 722),
            stageActual: nil
        )

        // Late WindowServer seam clamp (y=982) arriving 40ms after drop MUST NOT yank the chat app down!
        let postDropClamp = controller.handleSidebarFrameChanged(
            CGRect(x: 246, y: 982, width: sidebarWidth, height: 722),
            isResize: false,
            isInLiveResize: false,
            currentAppFrame: upperScreenApp,
            now: t + 0.04
        )
        XCTAssertTrue(postDropClamp.isEmpty, "Post-drop WindowServer seam clamp must NEVER enter settlingShell or yank app!")
        XCTAssertEqual(controller.mode, .idle)
        XCTAssertEqual(controller.workspaceFrame.origin.y, 1216)

        // Even 0.60s AFTER drop, an unarmed WindowServer sidebar move MUST NEVER enter settlingShell or yank the chat app back!
        let lateUnarmedClamp = controller.handleSidebarFrameChanged(
            CGRect(x: 246, y: 227, width: sidebarWidth, height: 722),
            isResize: false,
            isInLiveResize: false,
            currentAppFrame: upperScreenApp,
            now: t + 0.60
        )
        XCTAssertTrue(lateUnarmedClamp.isEmpty, "Unarmed sidebar windowDidMove must NEVER yank an external app back!")
        XCTAssertEqual(controller.mode, .idle)
        XCTAssertEqual(controller.workspaceFrame.origin.y, 1216)
    }

    // MARK: - 14. AXObserver Firing Before VSYNC During Mouse-Down Drag Must Not Starve .followingApp

    func testAXMovedBeforeVSyncWhileMouseDownDoesNotPreventFollowingAppPromotion() {
        let controller = makeController()
        var t: TimeInterval = 1400.0

        // User starts dragging chat app; AXObserver fires kAXMovedNotification BEFORE 120Hz tickVSync.
        let movedApp = CGRect(x: 260, y: 320, width: 1000, height: 700)
        let axActions = controller.handleAXExternalAppMoved(
            liveFrame: movedApp,
            isActiveAppResizable: true,
            isMouseDown: true,
            isOwnWindowInLiveResize: false,
            now: t
        )
        XCTAssertTrue(axActions.isEmpty, "AXObserver must defer to 120Hz VSYNC while mouse is held outside own windows")
        XCTAssertEqual(controller.mode, .idle)

        // Next 120Hz VSYNC tick sees movedApp != baseline and cleanly promotes into .followingApp!
        t += 0.008
        let vsyncActions = controller.tickVSync(
            now: t,
            activeAppLiveFrame: movedApp,
            isActiveAppResizable: true,
            hasActiveNativeWindow: true,
            isAXPusherIdle: true,
            isMouseDown: true,
            isOwnWindowInLiveResize: false,
            currentMouseLocation: CGPoint(x: 500, y: 980)
        )
        XCTAssertTrue(vsyncActions.contains(where: { if case .applyOwnWindows = $0 { return true }; return false }))
        if case .followingApp = controller.mode {
            // Expected!
        } else {
            XCTFail("Expected promotion into .followingApp, got \(controller.mode)")
        }

        // Release mouse -> cleanly runs finishFollowingApp with final applyOwnWindows + persist
        t += 0.016
        let dropActions = controller.tickVSync(
            now: t,
            activeAppLiveFrame: movedApp,
            isActiveAppResizable: true,
            hasActiveNativeWindow: true,
            isAXPusherIdle: true,
            isMouseDown: false,
            isOwnWindowInLiveResize: false,
            currentMouseLocation: CGPoint(x: 500, y: 980)
        )
        XCTAssertEqual(controller.mode, .idle)
        XCTAssertTrue(dropActions.contains(where: { if case .applyOwnWindows = $0 { return true }; return false }))
        XCTAssertTrue(dropActions.contains(where: { if case .schedulePersistWorkspace = $0 { return true }; return false }))
    }

    // MARK: - 15. Fast App-Window Flick During SettlingShell Interrupts Even With >14pt Lag

    func testFastAppDragDuringSettlingShellInterruptsEvenWithLargeWindowServerLag() {
        let controller = makeController()
        var t: TimeInterval = 1500.0

        _ = controller.beginProgrammaticShellMove(
            newWorkspaceFrame: CGRect(x: 300, y: 200, width: 1072, height: 700),
            preMoveAppFrame: initialContent,
            isAppSwitch: true,
            pushToActiveApp: true,
            initialPush: true,
            now: t
        )
        let appAtStart = CGRect(x: 372, y: 200, width: 1000, height: 700)

        // User grabs chat app titlebar right after switch -> establishes probe
        t += 0.02
        _ = controller.tickVSync(
            now: t,
            activeAppLiveFrame: appAtStart,
            isActiveAppResizable: true,
            hasActiveNativeWindow: true,
            isAXPusherIdle: true,
            isMouseDown: true,
            isOwnWindowInLiveResize: false,
            currentMouseLocation: CGPoint(x: 520, y: 880)
        )

        // User flicks cursor +55pt upward across a monitor seam, while WindowServer liveFrame lags by 25pt (+30pt)!
        t += 0.01
        let laggedApp = CGRect(x: 372, y: 230, width: 1000, height: 700)
        let actions = controller.tickVSync(
            now: t,
            activeAppLiveFrame: laggedApp,
            isActiveAppResizable: true,
            hasActiveNativeWindow: true,
            isAXPusherIdle: true,
            isMouseDown: true,
            isOwnWindowInLiveResize: false,
            currentMouseLocation: CGPoint(x: 520, y: 935)
        )

        XCTAssertTrue(actions.contains(.cancelAppPushes))
        if case .followingApp = controller.mode {
            // Expected!
        } else {
            XCTFail("Fast flick with 25pt lag must still interrupt .settlingShell into .followingApp, got \(controller.mode)")
        }
        XCTAssertEqual(controller.workspaceFrame.origin.y, 230)
    }

    // MARK: - 16. Small Idle Relayout While Typing Must Not Hide/Park Stacked Apps

    func testSmallIdleRelayoutWhileTypingDoesNotHideStackedApps() {
        let controller = makeController()
        var t: TimeInterval = 1600.0

        // 1.5pt relayout tweak (e.g. Qt/Electron input bar or DPI rounding) while idle
        let tinyRelayout = CGRect(x: 172, y: 101.5, width: 1000, height: 700)
        let smallActions = controller.tickVSync(
            now: t,
            activeAppLiveFrame: tinyRelayout,
            isActiveAppResizable: true,
            hasActiveNativeWindow: true,
            isAXPusherIdle: true,
            isMouseDown: false,
            isOwnWindowInLiveResize: false,
            currentMouseLocation: .zero
        )
        XCTAssertFalse(
            smallActions.contains(.hideStackedAppsIfNeeded),
            "Sub-8pt idle relayout while typing must NOT hide/park stacked background apps!"
        )
        XCTAssertTrue(smallActions.contains { if case .applyOwnWindows = $0 { return true }; return false })

        // Real window-manager snap (>= 8pt move) DOES hide stacked background apps
        t += 0.05
        let realMove = CGRect(x: 240, y: 101.5, width: 1000, height: 700)
        let bigActions = controller.tickVSync(
            now: t,
            activeAppLiveFrame: realMove,
            isActiveAppResizable: true,
            hasActiveNativeWindow: true,
            isAXPusherIdle: true,
            isMouseDown: false,
            isOwnWindowInLiveResize: false,
            currentMouseLocation: .zero
        )
        XCTAssertTrue(bigActions.contains(.hideStackedAppsIfNeeded))
    }

    // MARK: - 17. Subpixel Relayout During Text Selection Does Not Promote to FollowingApp

    func testSubpixelRelayoutDuringTextSelectionDoesNotPromoteToFollowingApp() {
        let controller = makeController()
        let t: TimeInterval = 1700.0

        // User holds mouse button down to highlight text inside chat app while frame jiggles 1.0pt
        let jitteredApp = CGRect(x: 172, y: 101.0, width: 1000, height: 700)
        let actions = controller.tickVSync(
            now: t,
            activeAppLiveFrame: jitteredApp,
            isActiveAppResizable: true,
            hasActiveNativeWindow: true,
            isAXPusherIdle: true,
            isMouseDown: true,
            isOwnWindowInLiveResize: false,
            currentMouseLocation: CGPoint(x: 420, y: 380)
        )
        XCTAssertEqual(controller.mode, .idle, "1pt jiggle during text selection must stay .idle, not enter .followingApp")
        XCTAssertFalse(actions.contains(.hideStackedAppsIfNeeded))
    }

    // MARK: - 18. Deterministic Min-Size Clamp Settles Early Without Hammering 5 AX Retries

    func testDeterministicClampSettlesEarlyWithoutHammeringFiveAXRetries() {
        let controller = WindowSyncController(
            workspaceFrame: CGRect(x: 500, y: 300, width: 672, height: 480),
            sidebarWidth: sidebarWidth
        )
        var t: TimeInterval = 1800.0
        let oldAppOrigin = CGRect(x: 100, y: 100, width: 700, height: 520)

        _ = controller.beginProgrammaticShellMove(
            newWorkspaceFrame: nil,
            preMoveAppFrame: oldAppOrigin,
            isAppSwitch: true,
            pushToActiveApp: true,
            initialPush: true,
            now: t
        )

        // App accepted top-left (572, maxY=780) and deterministically clamped to min size 700x520 (y=260).
        let minSizeClamped = CGRect(x: 572, y: 260, width: 700, height: 520)
        var retryPushCount = 0
        var settledAt: TimeInterval?

        for _ in 0..<125 {
            t += 0.01
            let actions = controller.tickVSync(
                now: t,
                activeAppLiveFrame: minSizeClamped,
                isActiveAppResizable: true,
                hasActiveNativeWindow: true,
                isAXPusherIdle: true,
                isMouseDown: false,
                isOwnWindowInLiveResize: false,
                currentMouseLocation: .zero
            )
            if actions.contains(where: { if case .pushActiveApp = $0 { return true }; return false }) {
                retryPushCount += 1
            }
            if controller.mode == .idle, settledAt == nil {
                settledAt = t - 1800.0
            }
        }

        XCTAssertEqual(retryPushCount, 1, "Deterministic clamp should settle after 1 retry instead of hammering 5 AX writes while typing")
        XCTAssertNotNil(settledAt)
        XCTAssertLessThan(settledAt ?? 99, 0.40, "Should adopt deterministic clamp well before the 1.10s timeout")
        XCTAssertEqual(controller.workspaceFrame, CGRect(x: 500, y: 260, width: 772, height: 520))
    }

    // MARK: - 19. Read-Only CGWindow Reverse-Lock Aligns Sidebar & Shared Footprint (Apple Messages)

    func testAdoptReadOnlyAppFrameAlignsSidebarAndContentForSystemProtectedApps() {
        let controller = makeController() // initial workspace: x=100, y=100, w=1072, h=700 (sidebarWidth=72)

        // Apple Messages sits at x=300, y=180, w=1024, h=768 (different height and position)
        let messagesFrame = CGRect(x: 300, y: 180, width: 1024, height: 768)
        let changed = controller.adoptReadOnlyAppFrame(messagesFrame)

        XCTAssertTrue(changed)
        XCTAssertEqual(controller.mode, .idle)
        XCTAssertEqual(controller.sidebarFrame, CGRect(x: 228, y: 180, width: 72, height: 768))
        XCTAssertEqual(controller.contentFrame, messagesFrame)

        // Repeating the exact same frame reports no movement (zero redundant sidebar updates)
        XCTAssertFalse(controller.adoptReadOnlyAppFrame(messagesFrame))

        // Tiny popup windows (< minimumObservedAppWidth/Height) are safely ignored
        XCTAssertFalse(controller.adoptReadOnlyAppFrame(CGRect(x: 0, y: 0, width: 120, height: 80)))
        XCTAssertEqual(controller.contentFrame, messagesFrame)
    }

    // MARK: - 20. Left-Edge Clamped Sidebar Visibility (Single vs Multi-Monitor)

    func testVisibleSidebarFrameClampsWhenOffScreenLeftEdgeOnSingleMonitor() {
        let singleScreen = [CGRect(x: 0, y: 0, width: 1512, height: 982)]
        // Chat window snapped flush at x=0 -> proposed sidebar is x=-72 (100% off-screen)
        let proposed = CGRect(x: -72, y: 100, width: 72, height: 740)
        let clamped = WindowSyncController.visibleSidebarFrame(for: proposed, screens: singleScreen)
        XCTAssertEqual(clamped, CGRect(x: 0, y: 100, width: 72, height: 740))

        // Normal on-screen position remains untouched
        let normal = CGRect(x: 120, y: 100, width: 72, height: 740)
        XCTAssertEqual(WindowSyncController.visibleSidebarFrame(for: normal, screens: singleScreen), normal)
    }

    func testVisibleSidebarFrameAllowsNegativeXWhenAdjacentMonitorCoversIt() {
        let dualScreens = [
            CGRect(x: -1920, y: 0, width: 1920, height: 1080), // Left external display
            CGRect(x: 0, y: 0, width: 1512, height: 982)       // Right primary display
        ]
        // Chat window at x=0 on primary display -> sidebar at x=-72 is 100% visible on the left display!
        let acrossSeam = CGRect(x: -72, y: 100, width: 72, height: 740)
        XCTAssertEqual(WindowSyncController.visibleSidebarFrame(for: acrossSeam, screens: dualScreens), acrossSeam)

        // Chat window at x=-1920 (far-left edge of left display) -> sidebar at x=-1992 clamps to x=-1920!
        let farLeft = CGRect(x: -1992, y: 100, width: 72, height: 740)
        XCTAssertEqual(
            WindowSyncController.visibleSidebarFrame(for: farLeft, screens: dualScreens),
            CGRect(x: -1920, y: 100, width: 72, height: 740)
        )
    }
}
