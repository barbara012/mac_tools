import CoreGraphics
import Foundation

/// Pure, unit-testable multi-monitor coordinate & overlay clamping math.
/// Prevents macOS "Displays have separate Spaces" from stealing/clipping overlay
/// windows or thrashing 2x/1x backing scales when the cursor approaches a screen edge.
enum ScreenGeometry {
    struct ClampedPlacement: Equatable {
        /// Clamped AppKit bottom-left window origin strictly inside the owning screen.
        let windowOrigin: CGPoint
        /// Compensating draw offset inside the view so visual coordinates stay pixel-exact.
        /// `flippedOffset` is for `isFlipped == true` views (`Drawing`); `unflippedOffset` is for `LaserView`.
        let flippedOffset: CGPoint
        let unflippedOffset: CGPoint
    }

    /// Bounding union of all connected displays in AppKit global coordinates.
    static func desktopBounds(for screens: [CGRect]) -> CGRect {
        guard let first = screens.first else { return .zero }
        return screens.dropFirst().reduce(first) { $0.union($1) }
    }

    /// Resolves which display owns `point` with optional edge hysteresis to avoid
    /// 1px seam oscillation when sliding along the border between two monitors.
    static func resolveScreen(
        for point: CGPoint,
        current: CGRect?,
        screens: [CGRect],
        hysteresis: CGFloat = 0
    ) -> CGRect? {
        guard !screens.isEmpty else { return current }

        // If the current display still exists and point is inside it (or within hysteresis margin),
        // keep ownership stable so sliding along a shared border never flickers.
        if let current, screens.contains(current) {
            if hysteresis > 0 {
                let expanded = current.insetBy(dx: -hysteresis, dy: -hysteresis)
                if containsInclusive(expanded, point) {
                    return current
                }
            } else if current.contains(point) {
                return current
            }
        }

        // 1. Standard half-open containment [minX, maxX) x [minY, maxY).
        if let exact = screens.first(where: { $0.contains(point) }) {
            return exact
        }

        // 2. Inclusive boundary containment (handles outer maxX / maxY edges cleanly,
        // preferring current screen if it still touches the point).
        if let current, screens.contains(current), containsInclusive(current, point) {
            return current
        }
        if let edgeMatch = screens.first(where: { containsInclusive($0, point) }) {
            return edgeMatch
        }

        // 3. Nearest display by Euclidean distance to rect (handles non-rectangular dead corners
        // across mismatched multi-monitor layouts without jumping to an unrelated main screen).
        return screens.min { distanceSquared(from: point, to: $0) < distanceSquared(from: point, to: $1) }
    }

    /// Clamps a fixed-size overlay window strictly inside `screen` and computes the exact
    /// internal drawing offset needed to render the visual anchor at `idealOrigin` unchanged.
    static func clampOverlay(
        idealOrigin: CGPoint,
        windowSize: CGSize,
        within screen: CGRect
    ) -> ClampedPlacement {
        let clampedX: CGFloat
        if screen.width >= windowSize.width {
            clampedX = min(max(idealOrigin.x, screen.minX), screen.maxX - windowSize.width)
        } else {
            clampedX = idealOrigin.x
        }

        let clampedY: CGFloat
        if screen.height >= windowSize.height {
            clampedY = min(max(idealOrigin.y, screen.minY), screen.maxY - windowSize.height)
        } else {
            clampedY = idealOrigin.y
        }

        let origin = CGPoint(x: clampedX, y: clampedY)
        // AppKit (unflipped, Y up): globalY = origin.y + localY + offsetY == idealOrigin.y + localY
        //   => unflippedOffset.y = idealOrigin.y - origin.y
        // Drawing (isFlipped = true, Y down): globalY = origin.y + (H - (localY + offsetY)) == idealOrigin.y + (H - localY)
        //   => flippedOffset.y = origin.y - idealOrigin.y
        return ClampedPlacement(
            windowOrigin: origin,
            flippedOffset: CGPoint(x: idealOrigin.x - origin.x, y: origin.y - idealOrigin.y),
            unflippedOffset: CGPoint(x: idealOrigin.x - origin.x, y: idealOrigin.y - origin.y)
        )
    }

    static func containsInclusive(_ rect: CGRect, _ point: CGPoint) -> Bool {
        point.x >= rect.minX && point.x <= rect.maxX
            && point.y >= rect.minY && point.y <= rect.maxY
    }

    static func distanceSquared(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx: CGFloat
        if point.x < rect.minX {
            dx = rect.minX - point.x
        } else if point.x > rect.maxX {
            dx = point.x - rect.maxX
        } else {
            dx = 0
        }
        let dy: CGFloat
        if point.y < rect.minY {
            dy = rect.minY - point.y
        } else if point.y > rect.maxY {
            dy = point.y - rect.maxY
        } else {
            dy = 0
        }
        return dx * dx + dy * dy
    }
}
