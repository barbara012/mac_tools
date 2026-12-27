import AppKit
import SwiftUI

/// Unified mac_tools Design System:
/// - Light Mode (aligned with LunaCal): solid alabaster #F3F4F5 canvas + pure #FFFFFF cards + 0.5pt hairline
/// - Dark Mode (aligned with CleanLens): solid charcoal #18181A canvas + #212124 cards + 0.5pt hairline
/// - Zero translucent wallpaper bleed-through; disciplined Green / Amber / Red semantic palette.
enum SnapTheme {
    static let accent = Color(red: 0.157, green: 0.718, blue: 0.318)           // Rich CTA fill (#28B751)
    static let statusReady = Color(red: 0.188, green: 0.820, blue: 0.345)      // #30D158
    static let statusWarn = Color(red: 0.996, green: 0.608, blue: 0.165)       // #FE9B2A
    static let statusError = Color(red: 0.920, green: 0.270, blue: 0.240)      // #EB453D

    /// High-contrast semantic green for text, badges, and icons across both modes.
    static func accentText(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.188, green: 0.820, blue: 0.345)                     // #30D158
            : Color(red: 0.078, green: 0.541, blue: 0.220)                     // #148A38 deep legible emerald
    }

    static func errorText(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.920, green: 0.270, blue: 0.240)
            : Color(red: 0.820, green: 0.180, blue: 0.160)
    }

    /// Solid opaque canvas backdrop (eliminates muddy background bleed-through).
    static func canvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.094, green: 0.094, blue: 0.102)                     // #18181A
            : Color(red: 0.953, green: 0.955, blue: 0.962)                     // #F3F4F5
    }

    /// Elevated opaque card surface (pure white in Light, matte charcoal #212124 in Dark).
    static func cardFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.130, green: 0.130, blue: 0.141)                     // #212124
            : Color.white
    }

    /// Subtle inset input / well surface.
    static func wellFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.055) : Color.black.opacity(0.045)
    }

    /// Hover row highlight.
    static func hoverFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.085) : Color.black.opacity(0.055)
    }

    /// Segmented control track background.
    static func trackFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.065) : Color.black.opacity(0.055)
    }

    /// Active segmented thumb (pure elevated white in Light mode, neutral graphite in Dark mode).
    static func thumbFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.15) : Color.white
    }

    /// Crisp 0.5pt hairline stroke.
    static func stroke(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.07)
    }

    /// Floating HUD window backdrop (solid opaque for razor-sharp reading contrast).
    static func hudBackdrop(_ scheme: ColorScheme) -> Color {
        canvas(scheme)
    }

    /// Settings canvas background.
    static func settingsCanvas(_ scheme: ColorScheme) -> Color {
        canvas(scheme)
    }
}

extension View {
    func snapCard(cornerRadius: CGFloat = 12) -> some View {
        modifier(SnapCardModifier(cornerRadius: cornerRadius))
    }
}

private struct SnapCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(
                shape
                    .fill(SnapTheme.cardFill(scheme))
                    .shadow(
                        color: scheme == .dark ? Color.clear : Color.black.opacity(0.03),
                        radius: scheme == .dark ? 0 : 5,
                        x: 0,
                        y: scheme == .dark ? 0 : 1.5
                    )
            )
            .overlay(
                shape.strokeBorder(SnapTheme.stroke(scheme), lineWidth: 0.5)
            )
            .clipShape(shape)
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

/// Crisp keycap badge (monochrome, high-legibility macOS shortcut style).
struct KeycapBadge: View {
    let text: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2.5)
            .background(
                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    .fill(SnapTheme.wellFill(scheme))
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
