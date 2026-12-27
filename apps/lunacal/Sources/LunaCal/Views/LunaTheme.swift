import SwiftUI

// MARK: - Apple Pro Dark Design System (Aligned with CleanLens & IcedAmericano)

public enum LunaTheme {
    // Disciplined semantic accents (Safe Green / Warm Amber / Calm Red / Neutral Slate)
    public static let safeGreen = Color(red: 0.188, green: 0.820, blue: 0.345)       // #30D158
    public static let safeGreenFill = Color(red: 0.157, green: 0.718, blue: 0.318)   // Rich CTA fill for white text
    public static let warmAmber = Color(red: 0.996, green: 0.608, blue: 0.165)       // #FE9B2A
    public static let calmRed = Color(red: 0.920, green: 0.270, blue: 0.240)         // #EB453D
    public static let slateGray = Color(red: 0.596, green: 0.596, blue: 0.616)       // #98989D

    // Pure achromatic charcoal (Dark) & crisp alabaster (Light) surfaces
    public static func canvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.094, green: 0.094, blue: 0.102)                           // #18181A
            : Color(red: 0.953, green: 0.955, blue: 0.962)                           // #F3F4F5
    }

    public static func card(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.130, green: 0.130, blue: 0.141)                           // #212124
            : Color.white
    }

    public static func cardElevated(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.162, green: 0.162, blue: 0.175)                           // #29292D
            : Color.white
    }

    public static func recessed(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.055)
            : Color.black.opacity(0.045)
    }

    public static func controlHover(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.09)
            : Color.black.opacity(0.065)
    }

    public static func controlActive(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.14)
            : Color.black.opacity(0.09)
    }

    public static func hairline(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.06)
            : Color.black.opacity(0.07)
    }

    public static func textPrimary(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.93)
            : Color.black.opacity(0.88)
    }

    public static func textSecondary(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.56)
            : Color.black.opacity(0.52)
    }

    public static func textTertiary(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.32)
            : Color.black.opacity(0.30)
    }
}

public extension View {
    /// Clean matte charcoal container card with whisper-soft 0.5pt outer hairline and optional top-left ambient glow.
    func lunaCard(cornerRadius: CGFloat = 14, topGlowTint: Color? = nil) -> some View {
        modifier(LunaCardModifier(cornerRadius: cornerRadius, topGlowTint: topGlowTint))
    }
}

private struct LunaCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let cornerRadius: CGFloat
    let topGlowTint: Color?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(
                ZStack {
                    shape.fill(LunaTheme.card(scheme))
                    if let glow = topGlowTint {
                        shape.fill(
                            RadialGradient(
                                colors: [
                                    glow.opacity(scheme == .dark ? 0.085 : 0.055),
                                    Color.clear
                                ],
                                center: .topLeading,
                                startRadius: 4,
                                endRadius: 210
                            )
                        )
                    }
                }
                .shadow(
                    color: scheme == .dark ? Color.clear : Color.black.opacity(0.035),
                    radius: scheme == .dark ? 0 : 6,
                    x: 0,
                    y: scheme == .dark ? 0 : 2
                )
            )
            .overlay(
                shape.strokeBorder(LunaTheme.hairline(scheme), lineWidth: 0.5)
            )
            .clipShape(shape)
    }
}

public struct LunaTactileButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.95

    public init(scale: CGFloat = 0.95) {
        self.scale = scale
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1.0)
            .animation(.spring(response: 0.18, dampingFraction: 0.72), value: configuration.isPressed)
    }
}
