import ChatDeckCore
import CoreGraphics
import XCTest

final class WindowFrameApplyPlanTests: XCTestCase {
    func testSameSizeUsesPositionOnly() {
        let plan = WindowFrameApplyPlan.plan(
            currentSize: CGSize(width: 960, height: 722),
            targetSize: CGSize(width: 960.5, height: 721.5),
            setSize: true
        )
        XCTAssertEqual(plan, .positionOnly)
    }

    func testGrowingUsesPositionFirstThenSize() {
        let plan = WindowFrameApplyPlan.plan(
            currentSize: CGSize(width: 800, height: 600),
            targetSize: CGSize(width: 960, height: 722),
            setSize: true
        )
        XCTAssertEqual(plan, .positionThenSize)
    }

    func testShrinkingUsesSizePositionSize() {
        let plan = WindowFrameApplyPlan.plan(
            currentSize: CGSize(width: 1200, height: 800),
            targetSize: CGSize(width: 960, height: 722),
            setSize: true
        )
        XCTAssertEqual(plan, .sizePositionSize)
    }

    func testSetSizeFalseAlwaysUsesPositionOnly() {
        let plan = WindowFrameApplyPlan.plan(
            currentSize: CGSize(width: 1200, height: 800),
            targetSize: CGSize(width: 960, height: 722),
            setSize: false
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

    func testBackgroundStrategyUsesShadowCoTrackOnlyForWeChatWithActiveCover() {
        XCTAssertEqual(
            BackgroundWindowStrategy.strategy(forBundleID: "com.tencent.xinWeChat", hasActiveNativeCoverWindow: true),
            .shadowCoTrack
        )
        XCTAssertEqual(
            BackgroundWindowStrategy.strategy(forBundleID: "com.tencent.xinWeChat", hasActiveNativeCoverWindow: false),
            .hideAndPreSync
        )
        XCTAssertEqual(
            BackgroundWindowStrategy.strategy(forBundleID: "com.tencent.qq", hasActiveNativeCoverWindow: true),
            .hideAndPreSync
        )
        XCTAssertEqual(
            BackgroundWindowStrategy.strategy(forBundleID: "ru.keepcoder.Telegram", hasActiveNativeCoverWindow: true),
            .hideAndPreSync
        )
    }

    func testShadowOverflowDetection() {
        XCTAssertFalse(BackgroundWindowStrategy.shouldHideShadowWindowForOverflow(
            actualSize: CGSize(width: 960, height: 722),
            targetSize: CGSize(width: 960, height: 722)
        ))
        XCTAssertFalse(BackgroundWindowStrategy.shouldHideShadowWindowForOverflow(
            actualSize: CGSize(width: 964, height: 724),
            targetSize: CGSize(width: 960, height: 722)
        ))
        XCTAssertTrue(BackgroundWindowStrategy.shouldHideShadowWindowForOverflow(
            actualSize: CGSize(width: 700, height: 520),
            targetSize: CGSize(width: 600, height: 520)
        ))
    }
}
