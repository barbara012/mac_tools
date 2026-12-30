import AppKit
import RimeStudioCore
import SwiftUI

// MARK: - Unified mac_tools Dual-Mode Visual System (Apple Pro Dark & Crisp Alabaster)

enum RimeTheme {
    static let canvasNSColor = NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(srgbRed: 0.094, green: 0.094, blue: 0.102, alpha: 1.0) // #18181A
            : NSColor(srgbRed: 0.953, green: 0.955, blue: 0.962, alpha: 1.0) // #F3F4F5
    }

    static let ctaGreenFill = Color(red: 0.157, green: 0.718, blue: 0.318) // #28B751

    static func greenText(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.188, green: 0.820, blue: 0.345) // #30D158
            : Color(red: 0.078, green: 0.541, blue: 0.220) // #148A38
    }

    static func amberText(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.996, green: 0.608, blue: 0.165) // #FE9B2A
            : Color(red: 0.784, green: 0.416, blue: 0.031) // #C86A08
    }

    static func redText(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.920, green: 0.270, blue: 0.240) // #EB453D
            : Color(red: 0.820, green: 0.180, blue: 0.160) // #D12E29
    }

    static func canvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.094, green: 0.094, blue: 0.102) // #18181A
            : Color(red: 0.953, green: 0.955, blue: 0.962) // #F3F4F5
    }

    static func sidebar(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.082, green: 0.082, blue: 0.090) // #151517
            : Color(red: 0.933, green: 0.937, blue: 0.946) // #EEEFF1
    }

    static func card(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.130, green: 0.130, blue: 0.141) // #212124
            : Color.white
    }

    static func recessed(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.055)
            : Color.black.opacity(0.045)
    }

    static func hoverFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.08)
            : Color.black.opacity(0.055)
    }

    static func pillActive(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.14)
            : Color.white
    }

    static func hairline(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.065)
            : Color.black.opacity(0.07)
    }

    static func separator(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.055)
            : Color.black.opacity(0.06)
    }

    static func textPrimary(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.93)
            : Color.black.opacity(0.88)
    }

    static func textSecondary(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.56)
            : Color.black.opacity(0.52)
    }

    static func textTertiary(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.36)
            : Color.black.opacity(0.34)
    }
}

extension RimeRGBA {
    var swiftUIColor: Color {
        Color(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    static func fromSwiftUIColor(_ color: Color) -> RimeRGBA {
        let nsColor = NSColor(color).usingColorSpace(.sRGB) ?? NSColor(color)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 1
        nsColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        return RimeRGBA(r: Double(r), g: Double(g), b: Double(b), a: Double(a))
    }
}

extension View {
    func rimeCard(cornerRadius: CGFloat = 14) -> some View {
        modifier(RimeCardModifier(cornerRadius: cornerRadius))
    }
}

private struct RimeCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(
                shape
                    .fill(RimeTheme.card(scheme))
                    .shadow(
                        color: scheme == .dark ? .clear : Color.black.opacity(0.03),
                        radius: 4,
                        y: 1
                    )
            )
            .overlay(
                shape.strokeBorder(RimeTheme.hairline(scheme), lineWidth: 0.5)
            )
    }
}
