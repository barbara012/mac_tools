import AppKit
import CoreGraphics

/// Renders crisp Retina template menu bar icons (cached by type + day).
@MainActor
public final class MenuBarIconRenderer {
    public static let shared = MenuBarIconRenderer()

    private var cache: [String: NSImage] = [:]

    private init() {}

    public func icon(for type: MenuBarIconType, day: Int) -> NSImage {
        let key = "\(type.rawValue)_\(day)"
        if let existing = cache[key] {
            return existing
        }

        let image: NSImage
        switch type {
        case .appIcon:
            image = renderMoonTemplate()
        case .rectangle:
            image = renderRectangle(day: day, filled: false)
        case .rectangleFill:
            image = renderRectangle(day: day, filled: true)
        case .calendar:
            image = renderCalendarBadge(day: day)
        }
        image.isTemplate = true
        cache[key] = image
        return image
    }

    private func renderMoonTemplate() -> NSImage {
        let size = NSSize(width: 17, height: 17)
        let img = NSImage(size: size, flipped: false) { _ in
            NSGraphicsContext.saveGraphicsState()
            let outer = NSBezierPath(ovalIn: CGRect(x: 1.5, y: 1.5, width: 14, height: 14))
            outer.addClip()
            NSColor.black.setFill()
            outer.fill()
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            let inner = NSBezierPath(ovalIn: CGRect(x: 5.8, y: 4.0, width: 12.2, height: 12.2))
            inner.fill()
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        return img
    }

    private func renderRectangle(day: Int, filled: Bool) -> NSImage {
        let size = NSSize(width: 19, height: 16)
        let img = NSImage(size: size, flipped: false) { rect in
            let box = CGRect(x: 1, y: 1, width: rect.width - 2, height: rect.height - 2)
            let path = NSBezierPath(roundedRect: box, xRadius: 3.5, yRadius: 3.5)

            let text = "\(day)" as NSString
            let font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .bold)

            if filled {
                NSColor.black.setFill()
                path.fill()
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: NSColor.black
                ]
                let tSize = text.size(withAttributes: attrs)
                let origin = CGPoint(
                    x: (rect.width - tSize.width) / 2.0,
                    y: (rect.height - tSize.height) / 2.0 - 0.3
                )
                NSGraphicsContext.current?.compositingOperation = .destinationOut
                text.draw(at: origin, withAttributes: attrs)
            } else {
                NSColor.black.setStroke()
                path.lineWidth = 1.4
                path.stroke()
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: NSColor.black
                ]
                let tSize = text.size(withAttributes: attrs)
                let origin = CGPoint(
                    x: (rect.width - tSize.width) / 2.0,
                    y: (rect.height - tSize.height) / 2.0 - 0.3
                )
                text.draw(at: origin, withAttributes: attrs)
            }
            return true
        }
        return img
    }

    private func renderCalendarBadge(day: Int) -> NSImage {
        let size = NSSize(width: 18, height: 17)
        let img = NSImage(size: size, flipped: false) { rect in
            // Outer rounded calendar body
            let body = CGRect(x: 1.2, y: 1.0, width: 15.6, height: 13.5)
            let outline = NSBezierPath(roundedRect: body, xRadius: 2.8, yRadius: 2.8)
            NSColor.black.setStroke()
            outline.lineWidth = 1.35
            outline.stroke()

            // Top header bar
            let header = CGRect(x: 1.2, y: 11.4, width: 15.6, height: 3.1)
            NSColor.black.setFill()
            NSBezierPath(roundedRect: header, xRadius: 1.2, yRadius: 1.2).fill()

            // Binding rings
            NSBezierPath(roundedRect: CGRect(x: 4.5, y: 13.5, width: 1.6, height: 2.6), xRadius: 0.7, yRadius: 0.7).fill()
            NSBezierPath(roundedRect: CGRect(x: 11.9, y: 13.5, width: 1.6, height: 2.6), xRadius: 0.7, yRadius: 0.7).fill()

            // Day number
            let text = "\(day)" as NSString
            let font = NSFont.monospacedDigitSystemFont(ofSize: 8.8, weight: .bold)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor.black
            ]
            let tSize = text.size(withAttributes: attrs)
            let origin = CGPoint(
                x: (rect.width - tSize.width) / 2.0,
                y: 1.7
            )
            text.draw(at: origin, withAttributes: attrs)
            return true
        }
        return img
    }
}
