import AppKit
import Darwin
import SwiftUI

// MARK: - Live RAM Metrics (for CleanMyMac-style Moon Menu Bar Dashboard)

struct MemoryStatus {
    let totalBytes: Int64
    let usedBytes: Int64
    let freeBytes: Int64

    var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(max(Double(usedBytes) / Double(totalBytes), 0), 1)
    }

    var pressureColor: Color {
        if usedFraction > 0.85 { return Color(red: 1.0, green: 0.36, blue: 0.48) }
        if usedFraction > 0.70 { return Color(red: 1.0, green: 0.68, blue: 0.24) }
        return Color(red: 0.24, green: 0.90, blue: 0.72)
    }

    static let empty = MemoryStatus(totalBytes: 1, usedBytes: 0, freeBytes: 0)
}

enum RAMMetrics {
    static func current() -> MemoryStatus {
        let total = Int64(ProcessInfo.processInfo.physicalMemory)
        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &vmStats) { ptr -> kern_return_t in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else {
            return MemoryStatus(totalBytes: max(1, total), usedBytes: 0, freeBytes: total)
        }
        let pageSize = Int64(vm_kernel_page_size)
        let active = Int64(vmStats.active_count) * pageSize
        let wired = Int64(vmStats.wire_count) * pageSize
        let compressed = Int64(vmStats.compressor_page_count) * pageSize
        let used = min(total, active + wired + compressed)
        let free = max(0, total - used)
        return MemoryStatus(totalBytes: max(1, total), usedBytes: used, freeBytes: free)
    }
}

// MARK: - Optional Gentle Sound Cues (CleanMyMac tactile feedback)

enum SoundCue {
    @MainActor static var isEnabled: Bool = true

    @MainActor static func playScanComplete() {
        guard isEnabled else { return }
        if let s = NSSound(named: NSSound.Name("Glass")) {
            s.volume = 0.35
            s.play()
        }
    }

    @MainActor static func playCleanSuccess() {
        guard isEnabled else { return }
        if let s = NSSound(named: NSSound.Name("Hero")) {
            s.volume = 0.42
            s.play()
        }
    }

    @MainActor static func playTick() {
        guard isEnabled else { return }
        if let s = NSSound(named: NSSound.Name("Pop")) {
            s.volume = 0.22
            s.play()
        }
    }
}

// MARK: - CleanMyMac Jewel-Toned Atmospheric Palettes Per Tab

struct TabAtmosphere {
    let topLeft: Color
    let bottomRight: Color
    let glowPrimary: Color
    let glowSecondary: Color
    let orbColors: [Color]

    static func forTab(_ tab: NavigationTab) -> TabAtmosphere {
        switch tab {
        case .overview:
            // Signature CleanMyMac Smart Care: Royal Violet -> Deep Berry Plum
            return TabAtmosphere(
                topLeft: Color(red: 0.23, green: 0.11, blue: 0.35),
                bottomRight: Color(red: 0.11, green: 0.08, blue: 0.20),
                glowPrimary: Color(red: 0.96, green: 0.26, blue: 0.62),
                glowSecondary: Color(red: 0.46, green: 0.32, blue: 0.98),
                orbColors: [Color(red: 0.98, green: 0.32, blue: 0.62), Color(red: 0.56, green: 0.28, blue: 0.98)]
            )
        case .deepClean:
            // Deep Ocean Teal -> Midnight Sapphire
            return TabAtmosphere(
                topLeft: Color(red: 0.07, green: 0.22, blue: 0.31),
                bottomRight: Color(red: 0.06, green: 0.11, blue: 0.19),
                glowPrimary: Color(red: 0.10, green: 0.86, blue: 0.78),
                glowSecondary: Color(red: 0.14, green: 0.56, blue: 0.98),
                orbColors: [Color(red: 0.10, green: 0.86, blue: 0.78), Color(red: 0.12, green: 0.56, blue: 0.96)]
            )
        case .uninstaller:
            // Deep Emerald -> Dark Pine Jade
            return TabAtmosphere(
                topLeft: Color(red: 0.08, green: 0.24, blue: 0.24),
                bottomRight: Color(red: 0.06, green: 0.12, blue: 0.15),
                glowPrimary: Color(red: 0.18, green: 0.88, blue: 0.66),
                glowSecondary: Color(red: 0.96, green: 0.36, blue: 0.46),
                orbColors: [Color(red: 0.98, green: 0.36, blue: 0.46), Color(red: 0.86, green: 0.18, blue: 0.34)]
            )
        case .spaceLens:
            // Nebula Indigo -> Deep Cobalt
            return TabAtmosphere(
                topLeft: Color(red: 0.11, green: 0.16, blue: 0.36),
                bottomRight: Color(red: 0.07, green: 0.09, blue: 0.20),
                glowPrimary: Color(red: 0.30, green: 0.64, blue: 1.0),
                glowSecondary: Color(red: 0.66, green: 0.36, blue: 1.0),
                orbColors: [Color(red: 0.26, green: 0.62, blue: 1.0), Color(red: 0.52, green: 0.34, blue: 0.98)]
            )
        case .wechatSpace:
            // Deep Pine Jade -> Midnight Emerald
            return TabAtmosphere(
                topLeft: Color(red: 0.06, green: 0.22, blue: 0.19),
                bottomRight: Color(red: 0.05, green: 0.11, blue: 0.13),
                glowPrimary: Color(red: 0.10, green: 0.86, blue: 0.54),
                glowSecondary: Color(red: 0.10, green: 0.72, blue: 0.92),
                orbColors: [Color(red: 0.12, green: 0.86, blue: 0.56), Color(red: 0.06, green: 0.66, blue: 0.72)]
            )
        case .installers:
            // Warm Amethyst -> Sunset Amber Twilight
            return TabAtmosphere(
                topLeft: Color(red: 0.26, green: 0.14, blue: 0.26),
                bottomRight: Color(red: 0.12, green: 0.09, blue: 0.16),
                glowPrimary: Color(red: 1.0, green: 0.60, blue: 0.20),
                glowSecondary: Color(red: 0.96, green: 0.32, blue: 0.52),
                orbColors: [Color(red: 1.0, green: 0.62, blue: 0.22), Color(red: 0.94, green: 0.34, blue: 0.36)]
            )
        case .history:
            // Obsidian Sapphire -> Shield Indigo
            return TabAtmosphere(
                topLeft: Color(red: 0.10, green: 0.17, blue: 0.31),
                bottomRight: Color(red: 0.06, green: 0.10, blue: 0.18),
                glowPrimary: Color(red: 0.36, green: 0.56, blue: 1.0),
                glowSecondary: Color(red: 0.20, green: 0.86, blue: 0.72),
                orbColors: [Color(red: 0.32, green: 0.56, blue: 1.0), Color(red: 0.24, green: 0.82, blue: 0.72)]
            )
        }
    }
}

// MARK: - Luminous Morphing Atmospheric Canvas (Zero-CPU GPU RadialGradients, Zero Layout Overflow!)

struct AtmosphericCanvas: View {
    let tab: NavigationTab

    var body: some View {
        let theme = TabAtmosphere.forTab(tab)
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let h = max(1, geo.size.height)
            let glow1 = min(w, h) * 0.95
            let glow2 = min(w, h) * 0.85
            ZStack {
                LinearGradient(
                    colors: [theme.topLeft, theme.bottomRight],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                // Static smooth radial light #1 (ZERO offscreen Gaussian blur, clipped to viewport!)
                RadialGradient(
                    colors: [theme.glowPrimary.opacity(0.24), theme.glowPrimary.opacity(0.08), .clear],
                    center: .center,
                    startRadius: 10,
                    endRadius: glow1 * 0.5
                )
                .frame(width: glow1, height: glow1)
                .offset(x: w * 0.16, y: -h * 0.22)

                // Static smooth radial light #2
                RadialGradient(
                    colors: [theme.glowSecondary.opacity(0.20), theme.glowSecondary.opacity(0.06), .clear],
                    center: .center,
                    startRadius: 10,
                    endRadius: glow2 * 0.5
                )
                .frame(width: glow2, height: glow2)
                .offset(x: -w * 0.14, y: h * 0.20)
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .drawingGroup(opaque: true)
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.55), value: tab)
    }
}

// MARK: - Soft Tonal Glass Surface (Borderless by default — pure depth, zero wireframe clutter!)

struct GlassSurface: ViewModifier {
    var cornerRadius: CGFloat = 16
    var highlightColor: Color? = nil
    var fillOpacity: Double = 0.065

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.white.opacity(fillOpacity))
            )
            .overlay(
                Group {
                    if let highlight = highlightColor {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(highlight.opacity(0.38), lineWidth: 1)
                    }
                }
            )
    }
}

extension View {
    func glassCard(cornerRadius: CGFloat = 16, highlight: Color? = nil, opacity: Double = 0.085) -> some View {
        modifier(GlassSurface(cornerRadius: cornerRadius, highlightColor: highlight, fillOpacity: opacity))
    }
}

// MARK: - Joyful Circular Animated Checkmark (Replaces boring square checkboxes!)

struct CircularCheckButton: View {
    let isChecked: Bool
    let accent: Color
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.62)) {
                action()
            }
        } label: {
            ZStack {
                Circle()
                    .fill(isChecked ? accent : Color.white.opacity(isHovered ? 0.14 : 0.06))
                    .frame(width: 21, height: 21)
                Circle()
                    .strokeBorder(
                        isChecked ? Color.white.opacity(0.35) : Color.white.opacity(isHovered ? 0.55 : 0.30),
                        lineWidth: 1.5
                    )
                    .frame(width: 21, height: 21)
                if isChecked {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10.5, weight: .black))
                        .foregroundStyle(.white)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .shadow(color: isChecked ? accent.opacity(0.45) : .clear, radius: 5, y: 2)
            .scaleEffect(isHovered ? 1.08 : 1.0)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Iconic CleanMyMac Tactile Floating Circular "SCAN / CLEAN" Orb Button!

private struct TactileOrbButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1.0)
            .animation(.spring(response: 0.18, dampingFraction: 0.62), value: configuration.isPressed)
    }
}

struct CleanOrbButton: View {
    let title: String
    let subtitle: String?
    let colors: [Color]
    let isSpinning: Bool
    let isDisabled: Bool
    let action: () -> Void

    @State private var isHovered = false
    @State private var rotation: Double = 0

    var body: some View {
        Button {
            guard !isDisabled else { return }
            SoundCue.playTick()
            action()
        } label: {
            ZStack {
                // Static outer halo ring (expands gently on hover — ZERO idle 120Hz background CPU!)
                Circle()
                    .stroke(
                        LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: isSpinning ? 2.2 : 1.4
                    )
                    .frame(width: 88, height: 88)
                    .scaleEffect(isHovered ? 1.07 : 1.0)
                    .opacity(isSpinning ? 0.72 : (isHovered ? 0.58 : 0.30))

                // Rotating radar sweep ring ONLY while actively scanning
                if isSpinning {
                    Circle()
                        .trim(from: 0.0, to: 0.36)
                        .stroke(
                            AngularGradient(colors: [.white.opacity(0.0), .white.opacity(0.95)], center: .center),
                            style: StrokeStyle(lineWidth: 3.2, lineCap: .round)
                        )
                        .frame(width: 80, height: 80)
                        .rotationEffect(.degrees(rotation))
                        .onAppear {
                            rotation = 0
                            withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) {
                                rotation = 360
                            }
                        }
                        .onDisappear {
                            var t = Transaction()
                            t.disablesAnimations = true
                            withTransaction(t) { rotation = 0 }
                        }
                }

                // Translucent outer glass bezel
                Circle()
                    .fill(Color.white.opacity(0.09))
                    .frame(width: 82, height: 82)

                // Core vivid glowing orb
                Circle()
                    .fill(
                        LinearGradient(
                            colors: colors,
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 70, height: 70)
                    .overlay(
                        Ellipse()
                            .fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.45), Color.white.opacity(0.0)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(width: 50, height: 28)
                            .offset(y: -15)
                    )
                    .shadow(color: (colors.first ?? .cyan).opacity(isHovered ? 0.65 : 0.42), radius: isHovered ? 18 : 10, y: 5)

                VStack(spacing: 1) {
                    Text(title)
                        .font(.system(size: 14.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    if let sub = subtitle, !sub.isEmpty {
                        Text(sub)
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.88))
                    }
                }
            }
            .contentShape(Circle())
            .scaleEffect(isHovered ? 1.06 : 1.0)
            .opacity(isDisabled ? 0.48 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.65), value: isHovered)
        }
        .buttonStyle(TactileOrbButtonStyle())
        .disabled(isDisabled)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Celebratory Sparkle Burst on Clean Complete

struct CelebrationOverlay: View {
    let reclaimedText: String
    let subtitle: String
    let onDismiss: () -> Void

    @State private var animateBurst = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture { onDismiss() }

            ZStack {
                // Radiating confetti/sparkle particles
                ForEach(0..<14, id: \.self) { idx in
                    let angle = Double(idx) * (360.0 / 14.0) * .pi / 180.0
                    let dist: CGFloat = animateBurst ? 135 : 14
                    let colors: [Color] = [.mint, .cyan, .pink, .yellow, .purple]
                    Image(systemName: idx % 2 == 0 ? "sparkle" : "circle.fill")
                        .font(.system(size: idx % 2 == 0 ? 15 : 8, weight: .bold))
                        .foregroundStyle(colors[idx % colors.count])
                        .offset(x: cos(angle) * dist, y: sin(angle) * dist)
                        .opacity(animateBurst ? 0.0 : 1.0)
                        .scaleEffect(animateBurst ? 1.4 : 0.4)
                }

                VStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [Color(red: 0.14, green: 0.88, blue: 0.64), Color(red: 0.04, green: 0.66, blue: 0.86)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 72, height: 72)
                            .shadow(color: Color.mint.opacity(0.55), radius: 18, y: 6)
                        Image(systemName: "checkmark")
                            .font(.system(size: 32, weight: .black))
                            .foregroundStyle(.white)
                    }
                    .scaleEffect(animateBurst ? 1.0 : 0.5)

                    Text("清理完成！")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)

                    Text("已为你释放 \(reclaimedText)")
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color(red: 0.34, green: 0.96, blue: 0.78))

                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 280)

                    Button {
                        onDismiss()
                    } label: {
                        Text("太棒了")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 28)
                            .padding(.vertical, 9)
                            .background(Capsule().fill(Color.white.opacity(0.18)))
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.32), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
                .padding(30)
                .background(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(Color(red: 0.12, green: 0.14, blue: 0.24).opacity(0.92))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.4), radius: 30, y: 12)
            }
        }
        .onAppear {
            withAnimation(.spring(response: 0.65, dampingFraction: 0.72)) {
                animateBurst = true
            }
        }
    }
}
