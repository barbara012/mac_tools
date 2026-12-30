import AppKit
import SwiftUI

// MARK: - Unified mac_tools Dual-Mode Visual System (Apple Pro Dark & Crisp Alabaster)

enum ChatDeckTheme {
    /// Dynamic AppKit window canvas color so `.titled` windows stay 100% opaque with native macOS
    /// corner masking, zero resize edge flash, and crisp native drop shadows in both Light & Dark modes.
    static let canvasNSColor = NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(srgbRed: 0.094, green: 0.094, blue: 0.102, alpha: 1.0) // #18181A
            : NSColor(srgbRed: 0.953, green: 0.955, blue: 0.962, alpha: 1.0) // #F3F4F5
    }

    /// Primary emerald CTA fill (paired with crisp white label)
    static let ctaGreenFill = Color(red: 0.157, green: 0.718, blue: 0.318) // #28B751

    /// Semantic green for active rail indicator, badges & status text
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

    /// Solid opaque base canvas — zero muddy wallpaper bleed-through
    static func canvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.094, green: 0.094, blue: 0.102) // #18181A
            : Color(red: 0.953, green: 0.955, blue: 0.962) // #F3F4F5
    }

    /// Elevated opaque card / pod surface
    static func card(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.130, green: 0.130, blue: 0.141) // #212124
            : Color.white
    }

    /// Sculpted active icon tile surface on the sidebar rail
    static func activeTile(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.165, green: 0.165, blue: 0.180) // #2A2A2E
            : Color.white
    }

    /// Recessed track / hover fill (borderless)
    static func recessed(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.06)
            : Color.black.opacity(0.048)
    }

    static func hoverFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.085)
            : Color.black.opacity(0.055)
    }

    /// Whisper-soft outer hairline (cards & active tile only; never wireframe button cages)
    static func hairline(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.07)
            : Color.black.opacity(0.07)
    }

    static func separator(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.06)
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

extension View {
    func chatDeckCard(cornerRadius: CGFloat = 14) -> some View {
        modifier(ChatDeckCardModifier(cornerRadius: cornerRadius))
    }
}

private struct ChatDeckCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(
                shape
                    .fill(ChatDeckTheme.card(scheme))
                    .shadow(
                        color: scheme == .dark ? .clear : Color.black.opacity(0.03),
                        radius: 4,
                        y: 1
                    )
            )
            .overlay(
                shape.strokeBorder(ChatDeckTheme.hairline(scheme), lineWidth: 0.5)
            )
    }
}
