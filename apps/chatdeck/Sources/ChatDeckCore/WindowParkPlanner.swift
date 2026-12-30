import CoreGraphics
import Foundation

/// Pure geometry helper for parking apps whose Accessibility handles break on `NSRunningApplication.hide()`
/// (notably Qt 6 WeChat 4.x) into a 1pt off-screen display corner during active drags, then quietly sliding
/// them back behind the opaque active chat window once the drag finishes.
public enum WindowParkPlanner {
    /// macOS WindowServer clamps windows so at least ~1pt horizontally and ~32pt above the Dock (~93pt total)
    /// remains inside a screen's edge. We test both the raw target rect and a vertical clamp envelope when
    /// verifying that a parked window will NOT bleed onto an adjacent monitor.
    private static let verticalClampEnvelope: CGFloat = 120.0

    /// Computes a Cocoa bottom-left window origin that parks `size` into a 1pt screen corner without bleeding
    /// onto any neighboring display in multi-monitor arrangements.
    public static func parkOrigin(forWindowSize size: CGSize, screens: [CGRect]) -> CGPoint? {
        guard !screens.isEmpty, size.width > 1, size.height > 1 else { return nil }

        // Prefer the primary screen (containing Cocoa origin (0, 0)) first so the bottom-right corner
        // sits behind/beside the primary Dock, then fall back to other screens.
        let orderedIndices = screens.indices.sorted { lhs, rhs in
            let lhsPrimary = screens[lhs].contains(CGPoint(x: 1, y: 1))
            let rhsPrimary = screens[rhs].contains(CGPoint(x: 1, y: 1))
            if lhsPrimary != rhsPrimary { return lhsPrimary }
            return lhs < rhs
        }

        // Pass 1: bottom-right corner of a screen with zero overlap on any other screen.
        for idx in orderedIndices {
            let screen = screens[idx]
            let candidate = CGPoint(x: screen.maxX - 1.0, y: screen.minY - size.height + 1.0)
            if !bleedsOntoOtherScreen(origin: candidate, size: size, hostIndex: idx, screens: screens) {
                return candidate
            }
        }

        // Pass 2: bottom-left corner of a screen with zero overlap on any other screen.
        for idx in orderedIndices {
            let screen = screens[idx]
            let candidate = CGPoint(x: screen.minX - size.width + 1.0, y: screen.minY - size.height + 1.0)
            if !bleedsOntoOtherScreen(origin: candidate, size: size, hostIndex: idx, screens: screens) {
                return candidate
            }
        }

        // Pass 3: global union bottom-right extreme fallback.
        let maxX = screens.map(\.maxX).max() ?? 1440
        let minY = screens.map(\.minY).min() ?? 0
        return CGPoint(x: maxX - 1.0, y: minY - size.height + 1.0)
    }

    /// Returns true if `frame` is currently parked almost entirely off-screen across all `screens`.
    public static func isWindowParked(_ frame: CGRect, screens: [CGRect]) -> Bool {
        let totalArea = frame.width * frame.height
        guard totalArea > 1 else { return false }

        var visibleArea: CGFloat = 0
        for screen in screens {
            let inter = frame.intersection(screen)
            if !inter.isNull && !inter.isEmpty {
                visibleArea += inter.width * inter.height
            }
        }
        return visibleArea < min(totalArea * 0.10, 15_000.0)
    }

    /// Returns true when the active native chat window fully covers `targetContentFrame` and is large enough
    /// to occlude a background app of `parkedSize` with zero peeking edges.
    public static func canSafelyRestBehindActiveWindow(
        parkedSize: CGSize,
        activeWindowFrame: CGRect,
        targetContentFrame: CGRect
    ) -> Bool {
        guard WindowSyncController.frameDelta(activeWindowFrame, targetContentFrame) <= 3.0 else {
            return false
        }
        return parkedSize.width <= activeWindowFrame.width + 2.0
            && parkedSize.height <= activeWindowFrame.height + 2.0
    }

    /// Determines whether parking a window currently at `currentFrame` to `parkOrigin` stays on the same
    /// display — correctly handling both bottom-right (Pass 1) and bottom-left (Pass 2) corner parks.
    public static func isParkOnSameScreen(
        currentFrame: CGRect?,
        parkOrigin: CGPoint,
        windowSize: CGSize,
        screens: [CGRect]
    ) -> Bool {
        guard screens.count > 1 else { return true }
        guard let cur = currentFrame else { return false }

        let curCenter = CGPoint(x: cur.midX, y: cur.midY)
        let curIdx = screens.firstIndex(where: { $0.contains(curCenter) })
            ?? largestIntersectingScreenIndex(for: cur, screens: screens)

        let parkRect = CGRect(origin: parkOrigin, size: windowSize)
        // A valid corner park overlaps its host screen by ~1pt in either the top-left (bottom-right park)
        // or top-right (bottom-left park) corner; insetBy(-2, -2) handles floating-point rounding cleanly.
        let dstIdx = screens.firstIndex(where: {
            let expanded = $0.insetBy(dx: -2, dy: -2)
            let inter = parkRect.intersection(expanded)
            return !inter.isNull && !inter.isEmpty
        })

        guard let curIdx, let dstIdx else { return false }
        return curIdx == dstIdx
    }

    private static func largestIntersectingScreenIndex(for rect: CGRect, screens: [CGRect]) -> Int? {
        var bestIdx: Int?
        var bestArea: CGFloat = 0
        for (idx, screen) in screens.enumerated() {
            let inter = rect.intersection(screen)
            if !inter.isNull && !inter.isEmpty {
                let area = inter.width * inter.height
                if area > bestArea {
                    bestArea = area
                    bestIdx = idx
                }
            }
        }
        return bestIdx
    }

    private static func bleedsOntoOtherScreen(
        origin: CGPoint,
        size: CGSize,
        hostIndex: Int,
        screens: [CGRect]
    ) -> Bool {
        let rawRect = CGRect(origin: origin, size: size)
        let clampedRect = CGRect(
            x: origin.x,
            y: origin.y + verticalClampEnvelope,
            width: size.width,
            height: size.height
        )
        for (idx, other) in screens.enumerated() where idx != hostIndex {
            let interRaw = rawRect.intersection(other)
            if !interRaw.isNull && interRaw.width > 1.0 && interRaw.height > 1.0 {
                return true
            }
            let interClamped = clampedRect.intersection(other)
            if !interClamped.isNull && interClamped.width > 1.0 && interClamped.height > 1.0 {
                return true
            }
        }
        return false
    }
}
