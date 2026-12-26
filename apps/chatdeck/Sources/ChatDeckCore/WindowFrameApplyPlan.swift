import CoreGraphics
import Foundation

/// Determines the minimal, zero-flash sequence of AX `position` / `size` calls needed to move a window.
/// Moving position FIRST (and skipping redundant `setWindowSize` calls when size already matches) cuts
/// cross-process AX latency by 3× and prevents windows from resizing visibly at their old detached origin.
public enum WindowFrameApplyPlan: Equatable, Sendable {
    /// Window already matches target size: send a single `AXPosition` IPC.
    case positionOnly
    /// Window needs to grow or adjust size on same/larger display: move to target origin FIRST, then resize.
    case positionThenSize
    /// Window is larger than target size (e.g. moving to a smaller display): shrink first, move, then finalize size.
    case sizePositionSize

    public static func plan(
        currentSize: CGSize?,
        targetSize: CGSize,
        setSize: Bool,
        tolerance: CGFloat = 1.5
    ) -> WindowFrameApplyPlan {
        guard setSize else { return .positionOnly }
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
