import AppKit
import IcedAmericanoCore
import SwiftUI

enum BrandColors {
    static let accentBlue = Color(red: 0.06, green: 0.54, blue: 1.0)
    static let accentElectric = Color(red: 0.24, green: 0.86, blue: 1.0)
    static let accentGreen = Color(red: 0.19, green: 0.86, blue: 0.45)
    static let accentOrange = Color(red: 1.0, green: 0.62, blue: 0.08)
    static let accentRed = Color(red: 1.0, green: 0.29, blue: 0.25)
    static let accentPurple = Color(red: 0.72, green: 0.36, blue: 0.98)
    static let accentCoffee = Color(red: 0.82, green: 0.58, blue: 0.36)

    static func baseCanvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.032, green: 0.035, blue: 0.048) : Color(red: 0.945, green: 0.952, blue: 0.972)
    }

    static func panelSurface(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.115, green: 0.122, blue: 0.145).opacity(0.86) : Color.white.opacity(0.86)
    }

    static func panelRecessed(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.055) : Color.black.opacity(0.044)
    }

    static func pill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.058)
    }
}

// MARK: - Native macOS 27 Interactive Liquid Glass Wrappers

extension View {
    @ViewBuilder
    func nativeLiquidGlass<S: Shape>(
        in shape: S,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        if #available(macOS 26.0, *) {
            if let tint {
                if interactive {
                    self.glassEffect(.regular.tint(tint).interactive(), in: shape)
                } else {
                    self.glassEffect(.regular.tint(tint), in: shape)
                }
            } else {
                if interactive {
                    self.glassEffect(.regular.interactive(), in: shape)
                } else {
                    self.glassEffect(.regular, in: shape)
                }
            }
        } else {
            self.background(.ultraThinMaterial, in: shape)
        }
    }

    /// Sculpted borderless translucent spatial deck (ZERO harsh wireframe strokes — pure light & depth).
    func spatialPanel(cornerRadius: CGFloat = 22) -> some View {
        self.modifier(SpatialPanelModifier(cornerRadius: cornerRadius))
    }

    /// Tactile macOS pointer hover lift with whisper-soft surface bloom.
    func hoverLift(scale: CGFloat = 1.015) -> some View {
        self.modifier(HoverLiftModifier(scale: scale))
    }
}

private struct SpatialPanelModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        // Pure single-pass GPU surface (NO live WindowServer .ultraThinMaterial blur inside ScrollViews!)
        // Keeps native Liquid Glass strictly for floating chrome while unlocking locked 120fps scrolling.
        content
            .background(
                shape
                    .fill(BrandColors.panelSurface(scheme))
                    .shadow(
                        color: scheme == .dark ? Color.black.opacity(0.28) : Color.black.opacity(0.045),
                        radius: scheme == .dark ? 14 : 10,
                        x: 0,
                        y: scheme == .dark ? 6 : 4
                    )
            )
            .clipShape(shape)
    }
}

private struct HoverLiftModifier: ViewModifier {
    let scale: CGFloat
    @State private var hovered = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(hovered ? scale : 1.0)
            .animation(.spring(response: 0.28, dampingFraction: 0.70), value: hovered)
            .onHover { hovered = $0 }
    }
}

struct TactileScaleButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.60), value: configuration.isPressed)
    }
}

// MARK: - Living Throughput-Reactive Atmospheric Mesh Canvas

/// Ultra-refined GPU atmospheric light field sitting behind the full-bleed spatial canvas.
/// - Stopped: Calm Obsidian Espresso Velvet (Dark) / Architectural Alabaster Mist (Light)
/// - Running: Smoothly transitions into deep electric cobalt + glacial cyan + emerald tide driven by throughput tier!
/// - Zero continuous timer ticks -> strictly 0.0% idle CPU while keeping native 120Hz Liquid Glass refraction!
struct AmbientAtmosphereCanvas: View, Equatable {
    let isRunning: Bool
    let throughputTier: Int
    @Environment(\.colorScheme) private var scheme

    nonisolated static func == (lhs: AmbientAtmosphereCanvas, rhs: AmbientAtmosphereCanvas) -> Bool {
        lhs.isRunning == rhs.isRunning && lhs.throughputTier == rhs.throughputTier
    }

    var body: some View {
        let intensity: Double = switch throughputTier {
        case 0: 0.0
        case 1: 0.35
        case 2: 0.58
        case 3: 0.80
        default: 1.0
        }
        let shift: Float = Float(intensity) * 0.06

        MeshGradient(
            width: 3,
            height: 3,
            points: [
                SIMD2(0.0, 0.0), SIMD2(0.5 + shift * 0.4, 0.0), SIMD2(1.0, 0.0),
                SIMD2(0.0, 0.5 - shift * 0.4), SIMD2(0.50 + shift, 0.44 - shift * 0.6), SIMD2(1.0, 0.5 + shift * 0.4),
                SIMD2(0.0, 1.0), SIMD2(0.48 - shift * 0.5, 1.0), SIMD2(1.0, 1.0)
            ],
            colors: meshColors(intensity: intensity)
        )
        .animation(.easeInOut(duration: 1.2), value: throughputTier)
        .animation(.easeInOut(duration: 0.8), value: isRunning)
        .ignoresSafeArea()
    }

    private func meshColors(intensity: Double) -> [Color] {
        if scheme == .dark {
            if isRunning {
                return [
                    Color(red: 0.025, green: 0.045, blue: 0.115),
                    Color(red: 0.030, green: 0.090 + intensity * 0.05, blue: 0.220 + intensity * 0.08),
                    Color(red: 0.025, green: 0.055, blue: 0.130),

                    Color(red: 0.030, green: 0.040, blue: 0.075),
                    Color(red: 0.040, green: 0.130 + intensity * 0.07, blue: 0.250 + intensity * 0.08),
                    Color(red: 0.030, green: 0.095 + intensity * 0.04, blue: 0.145),

                    Color(red: 0.025, green: 0.028, blue: 0.042),
                    Color(red: 0.035, green: 0.055, blue: 0.110),
                    Color(red: 0.032, green: 0.030, blue: 0.048)
                ]
            } else {
                // Calm Obsidian Espresso Velvet
                return [
                    Color(red: 0.048, green: 0.042, blue: 0.046),
                    Color(red: 0.068, green: 0.052, blue: 0.048),
                    Color(red: 0.038, green: 0.042, blue: 0.058),

                    Color(red: 0.035, green: 0.035, blue: 0.042),
                    Color(red: 0.062, green: 0.050, blue: 0.050),
                    Color(red: 0.038, green: 0.045, blue: 0.066),

                    Color(red: 0.028, green: 0.028, blue: 0.034),
                    Color(red: 0.040, green: 0.038, blue: 0.046),
                    Color(red: 0.030, green: 0.032, blue: 0.044)
                ]
            }
        } else {
            if isRunning {
                return [
                    Color(red: 0.89, green: 0.94, blue: 1.00),
                    Color(red: 0.84, green: 0.93, blue: 1.00),
                    Color(red: 0.90, green: 0.96, blue: 0.99),

                    Color(red: 0.94, green: 0.96, blue: 0.99),
                    Color(red: 0.86, green: 0.94, blue: 1.00),
                    Color(red: 0.89, green: 0.97, blue: 0.95),

                    Color(red: 0.95, green: 0.96, blue: 0.98),
                    Color(red: 0.91, green: 0.94, blue: 0.99),
                    Color(red: 0.95, green: 0.95, blue: 0.97)
                ]
            } else {
                // Architectural Alabaster & Warm Crema Mist
                return [
                    Color(red: 0.965, green: 0.952, blue: 0.940),
                    Color(red: 0.955, green: 0.952, blue: 0.962),
                    Color(red: 0.935, green: 0.950, blue: 0.978),

                    Color(red: 0.952, green: 0.952, blue: 0.962),
                    Color(red: 0.968, green: 0.954, blue: 0.942),
                    Color(red: 0.938, green: 0.948, blue: 0.972),

                    Color(red: 0.942, green: 0.944, blue: 0.958),
                    Color(red: 0.950, green: 0.948, blue: 0.958),
                    Color(red: 0.940, green: 0.944, blue: 0.960)
                ]
            }
        }
    }
}

// MARK: - Branded Atoms

struct AppIconBadge: View {
    let size: CGFloat
    private static let cachedImage: NSImage? = {
        if let url = Bundle.main.url(forResource: "coffee_badge", withExtension: "jpg"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        return NSApp.applicationIconImage
    }()

    var body: some View {
        if let img = Self.cachedImage {
            Image(nsImage: img)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
        } else {
            Image(systemName: "cup.and.saucer.fill")
                .font(.system(size: size * 0.55, weight: .semibold))
                .foregroundStyle(BrandColors.accentCoffee)
                .frame(width: size, height: size)
                .background(BrandColors.accentCoffee.opacity(0.16), in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
        }
    }
}

struct LatencySignalPill: View {
    let delayMs: Int?
    var isTesting: Bool = false
    var showBars: Bool = true
    var onTap: (() -> Void)? = nil

    private var tint: Color {
        guard let ms = delayMs else { return .secondary }
        if ms <= 0 { return BrandColors.accentRed }
        if ms < 140 { return BrandColors.accentGreen }
        if ms < 350 { return BrandColors.accentOrange }
        return BrandColors.accentRed
    }

    private var barLevel: Int {
        guard let ms = delayMs, ms > 0 else { return 0 }
        if ms < 140 { return 3 }
        if ms < 350 { return 2 }
        return 1
    }

    var body: some View {
        let content = HStack(spacing: 5) {
            if isTesting {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.68)
            } else {
                if showBars && delayMs != nil {
                    HStack(alignment: .bottom, spacing: 1.5) {
                        ForEach(1...3, id: \.self) { idx in
                            RoundedRectangle(cornerRadius: 1)
                                .fill(idx <= barLevel ? tint : tint.opacity(0.22))
                                .frame(width: 2.2, height: CGFloat(3.0 + Double(idx) * 2.5))
                        }
                    }
                }
                Text(Formatters.formatLatency(delayMs))
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tint)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(tint.opacity(delayMs == nil ? 0.08 : 0.14), in: Capsule())

        if let onTap {
            Button(action: onTap) { content }
                .buttonStyle(TactileScaleButtonStyle(scale: 0.90))
        } else {
            content
        }
    }
}

struct PolicyTag: View {
    let policy: String

    private var tint: Color {
        switch policy.uppercased() {
        case "DIRECT": return BrandColors.accentGreen
        case "REJECT", "REJECT-DROP": return BrandColors.accentRed
        default: return BrandColors.accentBlue
        }
    }

    var body: some View {
        Text(policy)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(tint)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.15), in: Capsule())
    }
}

struct ProcessMonogramBadge: View {
    let processName: String

    private var paletteColor: Color {
        let colors: [Color] = [
            BrandColors.accentBlue,
            BrandColors.accentGreen,
            BrandColors.accentPurple,
            BrandColors.accentOrange,
            BrandColors.accentElectric,
            BrandColors.accentCoffee
        ]
        var hash = 0
        for scalar in processName.unicodeScalars { hash = (hash &* 31) &+ Int(scalar.value) }
        return colors[abs(hash) % colors.count]
    }

    var body: some View {
        let letter = processName.first.map { String($0).uppercased() } ?? "•"
        Text(letter)
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .foregroundStyle(paletteColor)
            .frame(width: 26, height: 26)
            .background(paletteColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
