import AppKit
import SwiftUI

enum SnapTheme {
    static let accentBlue = Color(red: 0.06, green: 0.54, blue: 1.0)
    static let accentCyan = Color(red: 0.16, green: 0.78, blue: 0.96)
    static let accentGreen = Color(red: 0.18, green: 0.84, blue: 0.45)
    static let accentOrange = Color(red: 1.0, green: 0.62, blue: 0.10)
    static let accentRed = Color(red: 1.0, green: 0.30, blue: 0.26)
    static let accentPurple = Color(red: 0.68, green: 0.38, blue: 0.98)

    static func surface(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.11, green: 0.12, blue: 0.15).opacity(0.92) : Color.white.opacity(0.92)
    }

    static func recessed(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.045)
    }

    static func pill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.06)
    }

    static func hairline(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.08)
    }

    static var primaryGradient: LinearGradient {
        LinearGradient(
            colors: [accentBlue, Color(red: 0.02, green: 0.38, blue: 0.92)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

struct TactileScaleButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.95

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1.0)
            .animation(.spring(response: 0.20, dampingFraction: 0.68), value: configuration.isPressed)
    }
}

extension View {
    @ViewBuilder
    func glassSurface<S: Shape>(in shape: S) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
        }
    }
}
