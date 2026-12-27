import ChatDeckCore
import CoreGraphics
import XCTest

final class WindowParkPlannerTests: XCTestCase {
    func testTripleMonitorStackedLayoutPicksPrimaryBottomRightCornerWithZeroAdjacentOverlap() {
        let screens = [
            CGRect(x: 0, y: 0, width: 1512, height: 982),       // Primary Built-in Retina
            CGRect(x: -72, y: 982, width: 2560, height: 1440),  // Upper center external
            CGRect(x: -2632, y: 982, width: 2560, height: 1440) // Upper left external
        ]
        let winSize = CGSize(width: 960, height: 722)

        let origin = WindowParkPlanner.parkOrigin(forWindowSize: winSize, screens: screens)
        XCTAssertEqual(origin, CGPoint(x: 1511, y: -721))

        // Verify simulated WindowServer clamped frame (1511, -629) is detected as parked and never hits upper screens
        let clamped = CGRect(x: 1511, y: -629, width: 960, height: 722)
        XCTAssertTrue(WindowParkPlanner.isWindowParked(clamped, screens: screens))
        XCTAssertTrue(clamped.intersection(screens[1]).isNull)
        XCTAssertTrue(clamped.intersection(screens[2]).isNull)
    }

    func testSideBySideDualMonitorSkipsSharedSeamAndPicksOuterRightCorner() {
        let screens = [
            CGRect(x: 0, y: 0, width: 1512, height: 982),    // Left primary
            CGRect(x: 1512, y: 0, width: 1920, height: 1080) // Right external
        ]
        let winSize = CGSize(width: 960, height: 722)

        let origin = WindowParkPlanner.parkOrigin(forWindowSize: winSize, screens: screens)
        // Must NOT pick (1511, -721) because that would bleed 959px onto the right monitor!
        XCTAssertEqual(origin, CGPoint(x: 3431, y: -721))
    }

    func testSingleMonitorUsesBottomRightCorner() {
        let screens = [CGRect(x: 0, y: 0, width: 1512, height: 982)]
        let winSize = CGSize(width: 960, height: 722)

        let origin = WindowParkPlanner.parkOrigin(forWindowSize: winSize, screens: screens)
        XCTAssertEqual(origin, CGPoint(x: 1511, y: -721))
        XCTAssertFalse(WindowParkPlanner.isWindowParked(CGRect(x: 200, y: 150, width: 960, height: 722), screens: screens))
    }

    func testCanSafelyRestBehindActiveWindowRejectsSmallerActiveWindow() {
        let content = CGRect(x: 300, y: 200, width: 650, height: 500)
        // WeChat min-size 700x520 would poke out around a 650x500 active window -> reject!
        XCTAssertFalse(WindowParkPlanner.canSafelyRestBehindActiveWindow(
            parkedSize: CGSize(width: 700, height: 520),
            activeWindowFrame: content,
            targetContentFrame: content
        ))
        // Equal size -> safe!
        XCTAssertTrue(WindowParkPlanner.canSafelyRestBehindActiveWindow(
            parkedSize: CGSize(width: 650, height: 500),
            activeWindowFrame: content,
            targetContentFrame: content
        ))
        // Active window still lagging behind targetContent -> reject!
        XCTAssertFalse(WindowParkPlanner.canSafelyRestBehindActiveWindow(
            parkedSize: CGSize(width: 650, height: 500),
            activeWindowFrame: CGRect(x: 100, y: 200, width: 650, height: 500),
            targetContentFrame: content
        ))
    }
}
