import AppKit
import IcedAmericanoCore
import SwiftUI

// MARK: - Apple Pro Dark Unified Palette (Synced with CleanLens: Achromatic Charcoal + Green / Amber / Gray)

enum BrandColors {
    // Disciplined semantic accents (Safe Green / Warm Amber / Destructive Red / Neutral Slate)
    static let accentGreen = Color(red: 0.188, green: 0.820, blue: 0.345)        // #30D158
    static let accentGreenFill = Color(red: 0.157, green: 0.718, blue: 0.318)    // Rich CTA fill with crisp white text
    static let accentOrange = Color(red: 0.996, green: 0.608, blue: 0.165)       // #FE9B2A warm refined amber
    static let accentRed = Color(red: 0.92, green: 0.27, blue: 0.24)             // Calm destructive red
    static let accentBlue = accentGreen                                          // Unified primary active accent
    static let accentElectric = accentGreen
    static let accentPurple = Color(red: 0.596, green: 0.596, blue: 0.616)       // Neutral slate gray
    static let accentCoffee = Color(red: 0.76, green: 0.58, blue: 0.39)

    static func accentGreenText(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? accentGreen                                                        // #30D158
            : Color(red: 0.078, green: 0.541, blue: 0.220)                       // #148A38 high-contrast emerald
    }

    static func accentOrangeText(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? accentOrange                                                       // #FE9B2A
            : Color(red: 0.784, green: 0.416, blue: 0.031)                       // #C86A08 high-contrast amber
    }

    static func accentRedText(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? accentRed                                                          // #EB453D
            : Color(red: 0.820, green: 0.180, blue: 0.160)                       // #D12E29 high-contrast red
    }

    static func baseCanvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.094, green: 0.094, blue: 0.102)                       // #18181A pure neutral charcoal
            : Color(red: 0.953, green: 0.955, blue: 0.962)                       // #F3F4F5 pure alabaster
    }

    static func panelSurface(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.130, green: 0.130, blue: 0.141)                       // #212124 matte charcoal card
            : Color.white
    }

    static func panelElevated(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.158, green: 0.158, blue: 0.171)                       // #28282C
            : Color.white
    }

    static func panelRecessed(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.055) : Color.black.opacity(0.045)
    }

    static func pill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.075) : Color.black.opacity(0.058)
    }

    static func controlActive(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.15) : Color.black.opacity(0.09)
    }

    static func hairline(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.055) : Color.black.opacity(0.06)
    }
}

// MARK: - Native macOS Liquid Glass Wrappers & Crisp Pro Dark Surfaces

extension View {
    @ViewBuilder
    func nativeLiquidGlass<S: Shape>(
        in shape: S,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        #if compiler(>=6.2)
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
        #else
        self.background(.ultraThinMaterial, in: shape)
        #endif
    }

    /// Clean matte charcoal panel with whisper-soft 0.5pt hairline (zero noisy shadows or colored washes).
    func spatialPanel(cornerRadius: CGFloat = 18) -> some View {
        self.modifier(SpatialPanelModifier(cornerRadius: cornerRadius))
    }

    /// Subtle macOS pointer hover lift.
    func hoverLift(scale: CGFloat = 1.012) -> some View {
        self.modifier(HoverLiftModifier(scale: scale))
    }
}

private struct SpatialPanelModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(
                shape
                    .fill(BrandColors.panelSurface(scheme))
                    .shadow(
                        color: scheme == .dark ? Color.clear : Color.black.opacity(0.04),
                        radius: scheme == .dark ? 0 : 8,
                        x: 0,
                        y: scheme == .dark ? 0 : 3
                    )
            )
            .overlay(
                shape.strokeBorder(BrandColors.hairline(scheme), lineWidth: 0.5)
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
            .animation(.easeOut(duration: 0.16), value: hovered)
            .onHover { hovered = $0 }
    }
}

struct TactileScaleButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1.0)
            .animation(.spring(response: 0.20, dampingFraction: 0.68), value: configuration.isPressed)
    }
}

// MARK: - Serene Achromatic Pro Dark Canvas (Zero Loud Colored Background Casts)

struct AmbientAtmosphereCanvas: View, Equatable {
    let isRunning: Bool
    let throughputTier: Int
    @Environment(\.colorScheme) private var scheme

    nonisolated static func == (lhs: AmbientAtmosphereCanvas, rhs: AmbientAtmosphereCanvas) -> Bool {
        lhs.isRunning == rhs.isRunning && lhs.throughputTier == rhs.throughputTier
    }

    var body: some View {
        BrandColors.baseCanvas(scheme)
            .ignoresSafeArea()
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
                .clipShape(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
        } else {
            Image(systemName: "cup.and.saucer.fill")
                .font(.system(size: size * 0.55, weight: .semibold))
                .foregroundStyle(BrandColors.accentCoffee)
                .frame(width: size, height: size)
                .background(BrandColors.accentCoffee.opacity(0.14), in: RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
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
        .background(tint.opacity(delayMs == nil ? 0.08 : 0.13), in: Capsule())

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
        default: return BrandColors.accentOrange
        }
    }

    var body: some View {
        Text(policy)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(tint)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.14), in: Capsule())
    }
}

struct ProcessMonogramBadge: View {
    let processName: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let letter = processName.first.map { String($0).uppercased() } ?? "•"
        Text(letter)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(.primary.opacity(0.80))
            .frame(width: 26, height: 26)
            .background(BrandColors.panelRecessed(scheme), in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
    }
}
