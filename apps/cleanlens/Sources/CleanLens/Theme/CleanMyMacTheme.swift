import AppKit
import Darwin
import SwiftUI

// MARK: - Apple Pro Dark Design System (Borderless Tonal Depth + Disciplined Semantic Accents)

enum ProDark {
    // Pure neutral charcoal elevation ladder — separation comes from luminance, NOT wireframes
    static let canvasBase = Color(red: 0.094, green: 0.094, blue: 0.102)       // #18181A
    static let sidebarBg = Color(red: 0.110, green: 0.110, blue: 0.118)        // #1C1C1E
    static let cardBg = Color(red: 0.130, green: 0.130, blue: 0.141)           // #212124
    static let cardElevated = Color(red: 0.155, green: 0.155, blue: 0.168)     // #27272B
    static let controlFill = Color.white.opacity(0.075)
    static let controlHover = Color.white.opacity(0.115)
    static let controlActive = Color.white.opacity(0.16)
    static let dockBg = Color(red: 0.106, green: 0.106, blue: 0.114)           // #1B1B1D

    // Ultra-whisper 0.5pt hairlines (used ONLY on top-level cards, never on buttons or nested controls)
    static let hairline = Color.white.opacity(0.055)
    static let hairlineStrong = Color.white.opacity(0.10)

    // Calibrated neutral text hierarchy
    static let textPrimary = Color.white.opacity(0.92)
    static let textSecondary = Color.white.opacity(0.54)
    static let textTertiary = Color.white.opacity(0.34)

    // Disciplined semantic accents (Safe Green / Review Amber / Manual Gray / Destructive Red)
    static let safeGreen = Color(red: 0.188, green: 0.820, blue: 0.345)        // #30D158
    static let safeGreenFill = Color(red: 0.157, green: 0.718, blue: 0.318)    // Rich button green for white text
    static let reviewAmber = Color(red: 0.996, green: 0.608, blue: 0.165)      // #FE9B2A warm refined amber
    static let cautionOrange = Color(red: 0.96, green: 0.49, blue: 0.17)
    static let manualGray = Color(red: 0.596, green: 0.596, blue: 0.616)       // #98989D
    static let otherSlate = Color(red: 0.355, green: 0.355, blue: 0.373)       // #5A5A5F
    static let freeWedge = Color.white.opacity(0.065)
    static let trackMuted = Color.white.opacity(0.06)
    static let destructiveRed = Color(red: 0.92, green: 0.27, blue: 0.24)
}

// MARK: - Live RAM Metrics

struct MemoryStatus {
    let totalBytes: Int64
    let usedBytes: Int64
    let freeBytes: Int64

    var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(max(Double(usedBytes) / Double(totalBytes), 0), 1)
    }

    var pressureColor: Color {
        if usedFraction > 0.85 { return ProDark.destructiveRed }
        if usedFraction > 0.70 { return ProDark.reviewAmber }
        return ProDark.safeGreen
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

// MARK: - Optional Gentle Sound Cues

enum SoundCue {
    @MainActor static var isEnabled: Bool = true

    @MainActor static func playScanComplete() {
        guard isEnabled else { return }
        if let s = NSSound(named: NSSound.Name("Glass")) {
            s.volume = 0.32
            s.play()
        }
    }

    @MainActor static func playCleanSuccess() {
        guard isEnabled else { return }
        if let s = NSSound(named: NSSound.Name("Hero")) {
            s.volume = 0.38
            s.play()
        }
    }

    @MainActor static func playTick() {
        guard isEnabled else { return }
        if let s = NSSound(named: NSSound.Name("Pop")) {
            s.volume = 0.20
            s.play()
        }
    }
}

// MARK: - Serene Achromatic Pro Dark Canvas

struct AtmosphericCanvas: View {
    let tab: NavigationTab

    var body: some View {
        ProDark.canvasBase
            .ignoresSafeArea()
    }
}

// MARK: - Whisper-Subtle Tonal Card Surface (No Heavy Wireframes)

struct GlassSurface: ViewModifier {
    var cornerRadius: CGFloat = 14
    var highlightColor: Color? = nil
    var fillOpacity: Double = 0.085

    func body(content: Content) -> some View {
        let baseFill = fillOpacity >= 0.11 ? ProDark.cardElevated : ProDark.cardBg
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(baseFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        highlightColor.map { $0.opacity(0.32) } ?? ProDark.hairline,
                        lineWidth: 0.5
                    )
            )
    }
}

extension View {
    func glassCard(cornerRadius: CGFloat = 14, highlight: Color? = nil, opacity: Double = 0.085) -> some View {
        modifier(GlassSurface(cornerRadius: cornerRadius, highlightColor: highlight, fillOpacity: opacity))
    }
}

// MARK: - Borderless Tonal Checkbox (Zero Wireframe Clutter)

struct CircularCheckButton: View {
    let isChecked: Bool
    let accent: Color
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.20, dampingFraction: 0.76)) {
                action()
            }
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(isChecked ? accent : (isHovered ? ProDark.controlHover : ProDark.controlFill))
                    .frame(width: 18, height: 18)
                if isChecked {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.black.opacity(0.86))
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Semantic Multi-Segment Progress Bar (Perceptual Length + Exact Linear Risk Split)

struct SemanticSplitBar: View {
    let safeBytes: Int64
    let reviewBytes: Int64
    let manualBytes: Int64
    let referenceBytes: Int64
    var height: CGFloat = 5.5

    var body: some View {
        let s = max(0, safeBytes)
        let r = max(0, reviewBytes)
        let m = max(0, manualBytes)
        let total = s + r + m
        let linearRatio = min(1.0, Double(total) / Double(max(1, max(referenceBytes, total))))
        // Smooth perceptual curve (x^0.55) so 6 GB caches remain clearly legible alongside 110 GB VMs
        let perceptualRatio = total > 0 ? pow(linearRatio, 0.55) : 0

        let segments: [(id: Int, bytes: Int64, color: Color)] = [
            (0, s, ProDark.safeGreen),
            (1, r, ProDark.reviewAmber),
            (2, m, ProDark.manualGray)
        ].filter { $0.bytes > 0 }

        GeometryReader { geo in
            let w = geo.size.width
            let filledW = total > 0 ? min(w, max(8, w * perceptualRatio)) : 0
            let count = CGFloat(segments.count)
            let minSeg = count > 0 ? min(3.0, filledW / count) : 0
            let allocatable = max(0, filledW - minSeg * count)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(ProDark.trackMuted)

                if !segments.isEmpty {
                    HStack(spacing: 0) {
                        ForEach(segments, id: \.id) { seg in
                            let share = Double(seg.bytes) / Double(max(1, total))
                            Rectangle()
                                .fill(seg.color)
                                .frame(width: minSeg + allocatable * share)
                        }
                    }
                    .frame(width: filledW, alignment: .leading)
                    .clipShape(Capsule())
                }
            }
        }
        .frame(height: height)
    }
}

// MARK: - True Rounded-Corner Annular Sector Shape (Apple-Grade Sculpted Donut Segments)

private struct RoundedAnnularSector: Shape {
    var startAngle: Angle
    var endAngle: Angle
    var innerRadiusRatio: CGFloat
    var cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let outerR = min(rect.width, rect.height) * 0.5
        let innerR = outerR * innerRadiusRatio
        let thickness = outerR - innerR
        let startRad = CGFloat(startAngle.radians)
        let endRad = CGFloat(endAngle.radians)
        let sweep = endRad - startRad
        guard sweep > 0.008, thickness > 2 else { return Path() }

        // Clamp corner radius cleanly to both radial thickness and angular span so tiny slices never distort
        let maxOuterArcR = max(0.5, (sweep * outerR) * 0.42)
        let maxInnerArcR = max(0.5, (sweep * innerR) * 0.42)
        let rOut = min(cornerRadius, thickness * 0.46, maxOuterArcR)
        let rIn = min(cornerRadius * 0.85, thickness * 0.46, maxInnerArcR)

        let dThetaOut = rOut / max(1, outerR)
        let dThetaIn = rIn / max(1, innerR)

        func pt(_ r: CGFloat, _ a: CGFloat) -> CGPoint {
            CGPoint(x: center.x + r * cos(a), y: center.y + r * sin(a))
        }

        let outerStart = startRad + dThetaOut
        let outerEnd = endRad - dThetaOut
        let innerEnd = endRad - dThetaIn
        let innerStart = startRad + dThetaIn

        var path = Path()
        if outerEnd <= outerStart || innerEnd <= innerStart {
            // Very slim slice fallback: smooth capsule-like pill wedge
            path.move(to: pt(innerR, startRad))
            path.addArc(center: center, radius: outerR, startAngle: startAngle, endAngle: endAngle, clockwise: false)
            path.addArc(center: center, radius: innerR, startAngle: endAngle, endAngle: startAngle, clockwise: true)
            path.closeSubpath()
            return path
        }

        // Start along start-edge moving outward toward outer-start rounded corner
        path.move(to: pt(outerR - rOut, startRad))
        path.addQuadCurve(to: pt(outerR, outerStart), control: pt(outerR, startRad))

        // Outer circular arc
        path.addArc(
            center: center,
            radius: outerR,
            startAngle: Angle(radians: Double(outerStart)),
            endAngle: Angle(radians: Double(outerEnd)),
            clockwise: false
        )

        // Outer-end rounded corner -> inward edge
        path.addQuadCurve(to: pt(outerR - rOut, endRad), control: pt(outerR, endRad))
        path.addLine(to: pt(innerR + rIn, endRad))

        // Inner-end rounded corner
        path.addQuadCurve(to: pt(innerR, innerEnd), control: pt(innerR, endRad))

        // Inner circular arc (counter-clockwise back to start)
        path.addArc(
            center: center,
            radius: innerR,
            startAngle: Angle(radians: Double(innerEnd)),
            endAngle: Angle(radians: Double(innerStart)),
            clockwise: true
        )

        // Inner-start rounded corner -> close along start-edge
        path.addQuadCurve(to: pt(innerR + rIn, startRad), control: pt(innerR, startRad))
        path.closeSubpath()
        return path
    }
}

// MARK: - Sculpted Segmented Storage Donut Gauge (True Transparent Gaps + Separate Free Wedge!)

struct SegmentedStorageRing: View {
    let safeBytes: Int64
    let reviewBytes: Int64
    let manualBytes: Int64
    let otherUsedBytes: Int64
    let freeBytes: Int64
    let isScanning: Bool
    let scanProgress: Double

    @State private var spinAngle: Double = 0

    private struct Wedge: Identifiable {
        let id: String
        let startDeg: Double
        let endDeg: Double
        let topColor: Color
        let bottomColor: Color
    }

    private var wedges: [Wedge] {
        let rawEntries: [(String, Int64, Color, Color)] = [
            ("safe", max(0, safeBytes), Color(red: 0.24, green: 0.87, blue: 0.40), Color(red: 0.14, green: 0.72, blue: 0.30)),
            ("review", max(0, reviewBytes), Color(red: 1.0, green: 0.67, blue: 0.24), Color(red: 0.96, green: 0.54, blue: 0.12)),
            ("manual", max(0, manualBytes), Color(red: 0.66, green: 0.66, blue: 0.68), Color(red: 0.52, green: 0.52, blue: 0.55)),
            ("other", max(0, otherUsedBytes), Color(red: 0.40, green: 0.40, blue: 0.42), Color(red: 0.31, green: 0.31, blue: 0.33)),
            ("free", max(0, freeBytes), Color.white.opacity(0.075), Color.white.opacity(0.045))
        ].filter { $0.1 > 0 }

        guard !rawEntries.isEmpty else { return [] }

        let gapDeg = 3.2
        let usableDeg = max(10, 360.0 - Double(rawEntries.count) * gapDeg)
        let minDeg = 9.0

        // Allocate minimum legible angle to small non-zero slices, then distribute remainder proportionally
        let rawTotal = Double(rawEntries.reduce(Int64(0)) { $0 + $1.1 })
        var spans = rawEntries.map { max(minDeg, (Double($0.1) / rawTotal) * usableDeg) }
        let spanSum = spans.reduce(0, +)
        if spanSum > usableDeg {
            // Shrink only slices above minDeg proportionally so small slices stay crisp and total fits 360° EXACTLY
            let excess = spanSum - usableDeg
            let shrinkable = spans.reduce(0.0) { $0 + max(0, $1 - minDeg) }
            if shrinkable > 0 {
                spans = spans.map { s in
                    let room = max(0, s - minDeg)
                    return s - excess * (room / shrinkable)
                }
            }
        }

        // Start cleanly centered at 12 o'clock (-90°)
        var cursor = -90.0 - (spans.first ?? 0) * 0.5
        var out: [Wedge] = []
        for (idx, entry) in rawEntries.enumerated() {
            let span = spans[idx]
            out.append(Wedge(
                id: entry.0,
                startDeg: cursor,
                endDeg: cursor + span,
                topColor: entry.2,
                bottomColor: entry.3
            ))
            cursor += span + gapDeg
        }
        return out
    }

    var body: some View {
        ZStack {
            // Sculpted rounded-corner wedges with true transparent gaps between EVERY slice
            ForEach(wedges) { w in
                RoundedAnnularSector(
                    startAngle: .degrees(w.startDeg),
                    endAngle: .degrees(w.endDeg),
                    innerRadiusRatio: 0.715,
                    cornerRadius: 4.5
                )
                .fill(
                    LinearGradient(
                        colors: [w.topColor, w.bottomColor],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 152, height: 152)
            }

            if isScanning {
                Circle()
                    .trim(from: 0, to: max(0.18, min(0.85, scanProgress)))
                    .stroke(ProDark.safeGreen.opacity(0.85), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .frame(width: 164, height: 164)
                    .rotationEffect(.degrees(spinAngle))
                    .onAppear {
                        spinAngle = -90
                        withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) {
                            spinAngle = 270
                        }
                    }
                    .onDisappear {
                        var t = Transaction()
                        t.disablesAnimations = true
                        withTransaction(t) { spinAngle = -90 }
                    }
            }

            VStack(spacing: 2) {
                Text(isScanning ? "\(Int(scanProgress * 100))%" : ByteFmt.compactGB(safeBytes))
                    .font(.system(size: 21, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(safeBytes > 0 || isScanning ? ProDark.safeGreen : ProDark.textPrimary)
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(maxWidth: 100)
                Text(isScanning ? "扫描中" : "可安全释放")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(ProDark.textSecondary)
            }
        }
        .frame(width: 164, height: 164)
    }
}

// MARK: - Clean Celebration Overlay

struct CelebrationOverlay: View {
    let reclaimedText: String
    let subtitle: String
    let onDismiss: () -> Void

    @State private var animateBurst = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.58)
                .ignoresSafeArea()
                .onTapGesture { onDismiss() }

            ZStack {
                ForEach(0..<10, id: \.self) { idx in
                    let angle = Double(idx) * (360.0 / 10.0) * .pi / 180.0
                    let dist: CGFloat = animateBurst ? 116 : 14
                    let colors: [Color] = [ProDark.safeGreen, ProDark.reviewAmber, .white.opacity(0.7)]
                    Circle()
                        .fill(colors[idx % colors.count])
                        .frame(width: idx % 2 == 0 ? 5.5 : 4, height: idx % 2 == 0 ? 5.5 : 4)
                        .offset(x: cos(angle) * dist, y: sin(angle) * dist)
                        .opacity(animateBurst ? 0.0 : 0.9)
                }

                VStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .fill(ProDark.safeGreen.opacity(0.14))
                            .frame(width: 64, height: 64)
                        Image(systemName: "checkmark")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(ProDark.safeGreen)
                    }
                    .scaleEffect(animateBurst ? 1.0 : 0.72)

                    Text("清理完成")
                        .font(.system(size: 19, weight: .bold, design: .rounded))
                        .foregroundStyle(ProDark.textPrimary)

                    Text("已释放 \(reclaimedText)")
                        .font(.system(size: 16.5, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(ProDark.safeGreen)

                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(ProDark.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 280)

                    Button {
                        onDismiss()
                    } label: {
                        Text("完成")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(ProDark.textPrimary)
                            .padding(.horizontal, 28)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(ProDark.controlFill))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
                .padding(28)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(ProDark.cardBg)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(ProDark.hairlineStrong, lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(0.55), radius: 28, y: 12)
            }
        }
        .onAppear {
            withAnimation(.spring(response: 0.52, dampingFraction: 0.76)) {
                animateBurst = true
            }
        }
    }
}
