import CoreGraphics
import Foundation

/// Determines the optimal sequence of AX `position` / `size` calls needed to move a window reliably.
/// - Same display & same size: single `AXPosition` IPC (fast, no redundant layout).
/// - Same display & growing: `AXPosition` first, then `AXSize`.
/// - Cross-display, shrinking, or unknown size: `AXSize -> AXPosition -> AXSize` (required by macOS WindowServer
///   for reliable 1x <-> 2x cross-display moves).
public enum WindowFrameApplyPlan: Equatable, Sendable {
    case positionOnly
    case positionThenSize
    case sizePositionSize

    public static func plan(
        currentSize: CGSize?,
        targetSize: CGSize,
        setSize: Bool,
        isCrossDisplay: Bool = false,
        tolerance: CGFloat = 1.5
    ) -> WindowFrameApplyPlan {
        guard setSize else { return .positionOnly }
        if isCrossDisplay {
            return .sizePositionSize
        }
        guard let cur = currentSize, cur.width > 1, cur.height > 1 else {
            return .sizePositionSize
        }

        let widthDiff = abs(cur.width - targetSize.width)
        let heightDiff = abs(cur.height - targetSize.height)
        if widthDiff <= tolerance && heightDiff <= tolerance {
            return .positionOnly
        }

        if cur.width > targetSize.width + 2.0 || cur.height > targetSize.height + 2.0 {
            return .sizePositionSize
        }

        return .positionThenSize
    }
}
