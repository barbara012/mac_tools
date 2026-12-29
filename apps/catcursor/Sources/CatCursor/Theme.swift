import SwiftUI

// MARK: - Unified mac_tools Dual-Mode Design System (Apple Pro Dark & Crisp Alabaster)

enum CatTheme {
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

    static func pillActive(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.14)
            : Color.white
    }

    static func hairline(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.06)
            : Color.black.opacity(0.07)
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
    func catCard(cornerRadius: CGFloat = 14) -> some View {
        modifier(CatCardModifier(cornerRadius: cornerRadius))
    }
}

private struct CatCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(
                shape.fill(CatTheme.card(scheme))
                    .shadow(
                        color: scheme == .dark ? Color.clear : Color.black.opacity(0.035),
                        radius: scheme == .dark ? 0 : 6,
                        x: 0,
                        y: scheme == .dark ? 0 : 2
                    )
            )
            .overlay(
                shape.strokeBorder(CatTheme.hairline(scheme), lineWidth: 0.5)
            )
            .clipShape(shape)
    }
}
