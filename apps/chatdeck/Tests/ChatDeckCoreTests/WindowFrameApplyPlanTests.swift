import ChatDeckCore
import CoreGraphics
import XCTest

final class WindowFrameApplyPlanTests: XCTestCase {
    func testSameDisplaySameSizeUsesPositionOnly() {
        let plan = WindowFrameApplyPlan.plan(
            currentSize: CGSize(width: 960, height: 722),
            targetSize: CGSize(width: 960.5, height: 721.5),
            setSize: true,
            isCrossDisplay: false
        )
        XCTAssertEqual(plan, .positionOnly)
    }

    func testCrossDisplayAlwaysUsesSizePositionSizeEvenWhenSizeMatches() {
        let plan = WindowFrameApplyPlan.plan(
            currentSize: CGSize(width: 960, height: 722),
            targetSize: CGSize(width: 960, height: 722),
            setSize: true,
            isCrossDisplay: true
        )
        XCTAssertEqual(plan, .sizePositionSize)
    }

    func testSameDisplayGrowingUsesPositionFirstThenSize() {
        let plan = WindowFrameApplyPlan.plan(
            currentSize: CGSize(width: 800, height: 600),
            targetSize: CGSize(width: 960, height: 722),
            setSize: true,
            isCrossDisplay: false
        )
        XCTAssertEqual(plan, .positionThenSize)
    }

    func testSameDisplayShrinkingUsesSizePositionSize() {
        let plan = WindowFrameApplyPlan.plan(
            currentSize: CGSize(width: 1200, height: 800),
            targetSize: CGSize(width: 960, height: 722),
            setSize: true,
            isCrossDisplay: false
        )
        XCTAssertEqual(plan, .sizePositionSize)
    }

    func testSetSizeFalseAlwaysUsesPositionOnly() {
        let plan = WindowFrameApplyPlan.plan(
            currentSize: CGSize(width: 1200, height: 800),
            targetSize: CGSize(width: 960, height: 722),
            setSize: false,
            isCrossDisplay: true
        )
        XCTAssertEqual(plan, .positionOnly)
    }

    func testUnknownSizeFallsBackToSizePositionSize() {
        let plan = WindowFrameApplyPlan.plan(
            currentSize: nil,
            targetSize: CGSize(width: 960, height: 722),
            setSize: true
        )
        XCTAssertEqual(plan, .sizePositionSize)
    }
}
