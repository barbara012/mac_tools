import AppKit
import SwiftUI

/// Disciplined native macOS palette: crisp monochrome chrome + a single restrained sapphire accent.
/// Status colors are reserved strictly for live health dots and destructive hover states.
enum SnapTheme {
    static let accent = Color(red: 0.04, green: 0.48, blue: 1.0)
    static let statusReady = Color(red: 0.16, green: 0.78, blue: 0.42)
    static let statusWarn = Color(red: 0.92, green: 0.56, blue: 0.08)
    static let statusError = Color(red: 0.92, green: 0.24, blue: 0.22)

    /// Elevated card surface with crisp contrast in both Light (ceramic white) and Dark (obsidian glass) modes.
    static func cardFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.065) : Color.white.opacity(0.74)
    }

    /// Subtle inset input / well surface.
    static func wellFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.black.opacity(0.24) : Color.black.opacity(0.045)
    }

    /// Hover row highlight matching native macOS menu / Control Center vibrancy.
    static func hoverFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.065)
    }

    /// Segmented control track background.
    static func trackFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.065)
    }

    /// Active segmented thumb (pure elevated white in Light mode, luminous translucent in Dark mode).
    static func thumbFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.18) : Color.white.opacity(0.96)
    }

    /// Crisp 0.5pt hairline stroke.
    static func stroke(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.085)
    }

    /// Floating HUD window backdrop (clean, legible contrast without double-layer washout).
    static func hudBackdrop(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.105, green: 0.112, blue: 0.132).opacity(0.90)
            : Color(red: 0.965, green: 0.970, blue: 0.980).opacity(0.92)
    }

    /// Settings canvas background.
    static func settingsCanvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.095, green: 0.100, blue: 0.115)
            : Color(red: 0.955, green: 0.960, blue: 0.972)
    }
}

struct TactileScaleButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1.0)
            .animation(.spring(response: 0.18, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

struct SnapAppIcon: View {
    let size: CGFloat
    private static let cachedImage: NSImage? = {
        if let url = Bundle.main.url(forResource: "app_icon", withExtension: "jpg"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        return NSApp.applicationIconImage
    }()

    var body: some View {
        if let img = Self.cachedImage {
            Image(nsImage: img)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
        } else {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
        }
    }
}

/// Crisp keycap badge (monochrome, native macOS shortcut style).
struct KeycapBadge: View {
    let text: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(scheme == .dark ? Color.white.opacity(0.08) : Color.white.opacity(0.62))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(SnapTheme.stroke(scheme), lineWidth: 0.5)
            )
    }
}

/// Subtle ghost icon button with circular hover fill.
struct GhostIconButton: View {
    let icon: String
    var tint: Color = .secondary
    var size: CGFloat = 24
    var iconSize: CGFloat = 11.5
    var helpText: String = ""
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(hovered ? .primary : tint)
                .frame(width: size, height: size)
                .background(
                    Circle().fill(hovered ? SnapTheme.hoverFill(scheme) : Color.clear)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(helpText)
    }
}
