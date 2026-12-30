import CoreGraphics
import Foundation

/// Bidirectional codec between standard RGBA colors and Rime/Squirrel's BGR/ABGR hex notation:
/// - 6 hex digits: `0xBBGGRR` (opaque, alpha = 1.0)
/// - 8 hex digits: `0xAABBGGRR` (with alpha channel `AA`)
public struct RimeRGBA: Equatable, Hashable, Codable, Sendable {
    public var r: Double // 0...1
    public var g: Double // 0...1
    public var b: Double // 0...1
    public var a: Double // 0...1

    public init(r: Double, g: Double, b: Double, a: Double = 1.0) {
        self.r = min(max(r, 0), 1)
        self.g = min(max(g, 0), 1)
        self.b = min(max(b, 0), 1)
        self.a = min(max(a, 0), 1)
    }

    public init(hexRGB: UInt32, alpha: Double = 1.0) {
        self.r = Double((hexRGB >> 16) & 0xFF) / 255.0
        self.g = Double((hexRGB >> 8) & 0xFF) / 255.0
        self.b = Double(hexRGB & 0xFF) / 255.0
        self.a = min(max(alpha, 0), 1)
    }
}

public enum RimeColorCodec {
    /// Parses a Squirrel/Rime hex color (`0xBBGGRR` or `0xAABBGGRR`, case-insensitive, optional quotes/whitespace).
    public static func parseRimeHex(_ raw: String) -> RimeRGBA? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if (s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'")) {
            s = String(s.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if s.hasPrefix("0x") || s.hasPrefix("0X") {
            s = String(s.dropFirst(2))
        } else if s.hasPrefix("#") {
            // Note: Squirrel uses 0xBBGGRR; if a user manually wrote #RRGGBB, parse defensively as RGB.
            let hexStr = String(s.dropFirst())
            guard hexStr.count == 6, let val = UInt32(hexStr, radix: 16) else { return nil }
            return RimeRGBA(hexRGB: val, alpha: 1.0)
        }

        guard s.count == 6 || s.count == 8, let value = UInt32(s, radix: 16) else {
            return nil
        }

        if s.count == 6 {
            let b = Double((value >> 16) & 0xFF) / 255.0
            let g = Double((value >> 8) & 0xFF) / 255.0
            let r = Double(value & 0xFF) / 255.0
            return RimeRGBA(r: r, g: g, b: b, a: 1.0)
        } else {
            let a = Double((value >> 24) & 0xFF) / 255.0
            let b = Double((value >> 16) & 0xFF) / 255.0
            let g = Double((value >> 8) & 0xFF) / 255.0
            let r = Double(value & 0xFF) / 255.0
            return RimeRGBA(r: r, g: g, b: b, a: a)
        }
    }

    /// Formats `RimeRGBA` into canonical Squirrel/Rime hex (`0xBBGGRR` when opaque, `0xAABBGGRR` when translucent).
    public static func toRimeHex(_ color: RimeRGBA) -> String {
        let r = Int(round(min(max(color.r, 0), 1) * 255.0))
        let g = Int(round(min(max(color.g, 0), 1) * 255.0))
        let b = Int(round(min(max(color.b, 0), 1) * 255.0))
        let a = Int(round(min(max(color.a, 0), 1) * 255.0))
        if a >= 255 {
            return String(format: "0x%02X%02X%02X", b, g, r)
        } else {
            return String(format: "0x%02X%02X%02X%02X", a, b, g, r)
        }
    }

    /// Formats `RimeRGBA` into human-friendly CSS `#RRGGBB` (or `#RRGGBBAA`) for UI display.
    public static func toDisplayRGBHex(_ color: RimeRGBA) -> String {
        let r = Int(round(min(max(color.r, 0), 1) * 255.0))
        let g = Int(round(min(max(color.g, 0), 1) * 255.0))
        let b = Int(round(min(max(color.b, 0), 1) * 255.0))
        let a = Int(round(min(max(color.a, 0), 1) * 255.0))
        if a >= 255 {
            return String(format: "#%02X%02X%02X", r, g, b)
        } else {
            return String(format: "#%02X%02X%02X (%d%%)", r, g, b, Int(round(Double(a) / 2.55)))
        }
    }
}
