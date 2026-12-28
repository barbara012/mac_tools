import AppKit
import IcedAmericanoCore
import QuartzCore
import SwiftUI

/// Zero-SwiftUI-layout CoreAnimation GPU dual-channel telemetry waveform.
/// Driven by native `CADisplayLink` (60fps when focused, 30fps when visible in background,
/// 0% CPU when hidden/occluded/switched away) with a 1-second phase-locked cubic Bezier
/// lookahead buffer and De Casteljau tip truncation so the leading-edge orb rides the curve
/// seamlessly with zero 1Hz jumps.
struct TrafficWaveformView: NSViewRepresentable {
    let history: [TrafficSample]
    let isActive: Bool
    var isFocused: Bool = true
    var isDark: Bool = true
    var showGrid: Bool = true

    func makeNSView(context: Context) -> WaveformCALayerView {
        let view = WaveformCALayerView()
        view.configure(history: history, isActive: isActive, isFocused: isFocused, isDark: isDark, showGrid: showGrid)
        return view
    }

    func updateNSView(_ nsView: WaveformCALayerView, context: Context) {
        nsView.configure(history: history, isActive: isActive, isFocused: isFocused, isDark: isDark, showGrid: showGrid)
    }

    static func dismantleNSView(_ nsView: WaveformCALayerView, coordinator: ()) {
        nsView.teardown()
    }
}

@MainActor
final class WaveformCALayerView: NSView {
    override var isFlipped: Bool { true }

    private let windowSeconds: TimeInterval = 36.0
    private let lookaheadDelay: TimeInterval = 1.08
    private let rightOrbInset: CGFloat = 14.0

    private var history: [TrafficSample] = []
    private var isActive: Bool = false
    private var isFocused: Bool = true
    private var isDark: Bool = true
    private var showGrid: Bool = true
    private var lastGridSize: CGSize = .zero

    // Smoothly damped state for C1 glitch-free motion
    private var smoothedPeak: Double = 64 * 1024
    private var displayClock: TimeInterval?
    private var lastFrameWallTime: TimeInterval?

    private nonisolated(unsafe) var displayLink: CADisplayLink?

    // CoreAnimation layers
    private let gridLayer = CAShapeLayer()

    private let upFillGradient = CAGradientLayer()
    private let upFillMask = CAShapeLayer()
    private let upGlowLayer = CAShapeLayer()
    private let upStrokeGradient = CAGradientLayer()
    private let upStrokeMask = CAShapeLayer()

    private let downFillGradient = CAGradientLayer()
    private let downFillMask = CAShapeLayer()
    private let downGlowLayer = CAShapeLayer()
    private let downStrokeGradient = CAGradientLayer()
    private let downStrokeMask = CAShapeLayer()

    private let upOrbHaloLayer = CALayer()
    private let upOrbCoreLayer = CALayer()
    private let orbHaloLayer = CALayer()
    private let orbCoreLayer = CALayer()
    private var orbPulseRunning = false

    // Disciplined Pro Dark dual-semantic channels: Download = Apple Green, Upload = Warm Amber
    private static let downRGB = (r: CGFloat(0.188), g: CGFloat(0.820), b: CGFloat(0.345))
    private static let upRGB = (r: CGFloat(0.996), g: CGFloat(0.608), b: CGFloat(0.165))

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setupLayers()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        setupLayers()
    }

    deinit {
        displayLink?.invalidate()
        displayLink = nil
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            stopDisplayLink()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            syncAnimationAndRender()
        }
    }

    override func layout() {
        super.layout()
        let b = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gridLayer.frame = b
        upFillGradient.frame = b
        upFillMask.frame = b
        upGlowLayer.frame = b
        upStrokeGradient.frame = b
        upStrokeMask.frame = b
        downFillGradient.frame = b
        downFillMask.frame = b
        downGlowLayer.frame = b
        downStrokeGradient.frame = b
        downStrokeMask.frame = b
        if b.size != lastGridSize {
            lastGridSize = b.size
            rebuildGridPath(size: b.size)
        }
        renderFrame(now: Date().timeIntervalSinceReferenceDate)
        CATransaction.commit()
    }

    func teardown() {
        stopDisplayLink()
    }

    func configure(history: [TrafficSample], isActive: Bool, isFocused: Bool, isDark: Bool, showGrid: Bool) {
        if history.isEmpty && !self.history.isEmpty {
            displayClock = nil
            smoothedPeak = 64 * 1024
        }
        self.history = history
        self.isActive = isActive
        self.isFocused = isFocused
        if self.isDark != isDark {
            self.isDark = isDark
            applyThemeColors()
        }
        if self.showGrid != showGrid {
            self.showGrid = showGrid
            gridLayer.isHidden = !showGrid
        }
        syncAnimationAndRender()
    }

    private func setupLayers() {
        guard let root = self.layer else { return }
        root.masksToBounds = true
        root.backgroundColor = CGColor.clear

        // Subtle architectural telemetry horizon hairlines
        gridLayer.fillColor = nil
        gridLayer.lineWidth = 0.75
        gridLayer.lineDashPattern = [3, 5]
        root.addSublayer(gridLayer)

        configureChannelLayers(
            root: root,
            rgb: Self.upRGB,
            strokeWidth: 1.5,
            fillTopAlpha: 0.16,
            fillGradient: upFillGradient,
            fillMask: upFillMask,
            glowLayer: upGlowLayer,
            strokeGradient: upStrokeGradient,
            strokeMask: upStrokeMask
        )

        configureChannelLayers(
            root: root,
            rgb: Self.downRGB,
            strokeWidth: 2.3,
            fillTopAlpha: 0.30,
            fillGradient: downFillGradient,
            fillMask: downFillMask,
            glowLayer: downGlowLayer,
            strokeGradient: downStrokeGradient,
            strokeMask: downStrokeMask
        )

        // Secondary upload leading-edge pulse orb (warm amber, slightly more compact & layered beneath download orb)
        upOrbHaloLayer.bounds = CGRect(x: 0, y: 0, width: 15, height: 15)
        upOrbHaloLayer.cornerRadius = 7.5
        upOrbHaloLayer.backgroundColor = CGColor(red: Self.upRGB.r, green: Self.upRGB.g, blue: Self.upRGB.b, alpha: 0.30)
        upOrbHaloLayer.isHidden = true
        root.addSublayer(upOrbHaloLayer)

        upOrbCoreLayer.bounds = CGRect(x: 0, y: 0, width: 6.5, height: 6.5)
        upOrbCoreLayer.cornerRadius = 3.25
        upOrbCoreLayer.backgroundColor = CGColor(red: 1, green: 1, blue: 1, alpha: 1.0)
        upOrbCoreLayer.borderWidth = 1.4
        upOrbCoreLayer.borderColor = CGColor(red: Self.upRGB.r, green: Self.upRGB.g, blue: Self.upRGB.b, alpha: 1.0)
        upOrbCoreLayer.isHidden = true
        root.addSublayer(upOrbCoreLayer)

        // Primary download leading-edge glowing telemetry pulse orb (GPU-animated breathing halo)
        orbHaloLayer.bounds = CGRect(x: 0, y: 0, width: 18, height: 18)
        orbHaloLayer.cornerRadius = 9
        orbHaloLayer.backgroundColor = CGColor(red: Self.downRGB.r, green: Self.downRGB.g, blue: Self.downRGB.b, alpha: 0.34)
        orbHaloLayer.isHidden = true
        root.addSublayer(orbHaloLayer)

        orbCoreLayer.bounds = CGRect(x: 0, y: 0, width: 8, height: 8)
        orbCoreLayer.cornerRadius = 4
        orbCoreLayer.backgroundColor = CGColor(red: 1, green: 1, blue: 1, alpha: 1.0)
        orbCoreLayer.borderWidth = 1.6
        orbCoreLayer.borderColor = CGColor(red: Self.downRGB.r, green: Self.downRGB.g, blue: Self.downRGB.b, alpha: 1.0)
        orbCoreLayer.isHidden = true
        root.addSublayer(orbCoreLayer)

        applyThemeColors()
    }

    private func applyThemeColors() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gridLayer.strokeColor = isDark
            ? CGColor(red: 1, green: 1, blue: 1, alpha: 0.055)
            : CGColor(red: 0, green: 0, blue: 0, alpha: 0.055)
        upOrbHaloLayer.backgroundColor = CGColor(
            red: Self.upRGB.r,
            green: Self.upRGB.g,
            blue: Self.upRGB.b,
            alpha: isDark ? 0.30 : 0.26
        )
        orbHaloLayer.backgroundColor = CGColor(
            red: Self.downRGB.r,
            green: Self.downRGB.g,
            blue: Self.downRGB.b,
            alpha: isDark ? 0.32 : 0.28
        )
        CATransaction.commit()
    }

    private func configureChannelLayers(
        root: CALayer,
        rgb: (r: CGFloat, g: CGFloat, b: CGFloat),
        strokeWidth: CGFloat,
        fillTopAlpha: CGFloat,
        fillGradient: CAGradientLayer,
        fillMask: CAShapeLayer,
        glowLayer: CAShapeLayer,
        strokeGradient: CAGradientLayer,
        strokeMask: CAShapeLayer
    ) {
        fillGradient.colors = [
            CGColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: fillTopAlpha),
            CGColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: fillTopAlpha * 0.28),
            CGColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 0.0)
        ]
        fillGradient.startPoint = CGPoint(x: 0.5, y: 0.0)
        fillGradient.endPoint = CGPoint(x: 0.5, y: 1.0)
        fillMask.fillColor = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        fillMask.strokeColor = nil
        fillGradient.mask = fillMask
        root.addSublayer(fillGradient)

        glowLayer.fillColor = nil
        glowLayer.strokeColor = CGColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 0.14)
        glowLayer.lineWidth = strokeWidth * 2.4
        glowLayer.lineCap = .round
        glowLayer.lineJoin = .round
        root.addSublayer(glowLayer)

        strokeGradient.colors = [
            CGColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 0.32),
            CGColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 0.92),
            CGColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1.0)
        ]
        strokeGradient.startPoint = CGPoint(x: 0.0, y: 0.5)
        strokeGradient.endPoint = CGPoint(x: 1.0, y: 0.5)
        strokeMask.fillColor = nil
        strokeMask.strokeColor = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        strokeMask.lineWidth = strokeWidth
        strokeMask.lineCap = .round
        strokeMask.lineJoin = .round
        strokeGradient.mask = strokeMask
        root.addSublayer(strokeGradient)
    }

    private func rebuildGridPath(size: CGSize) {
        let w = size.width
        let h = size.height
        guard w > 12, h > 12 else {
            gridLayer.path = nil
            return
        }
        let path = CGMutablePath()
        for frac in [CGFloat(0.28), CGFloat(0.56), CGFloat(0.84)] {
            let gy = h * frac
            path.move(to: CGPoint(x: 0, y: gy))
            path.addLine(to: CGPoint(x: w, y: gy))
        }
        gridLayer.path = path
    }

    private func syncAnimationAndRender() {
        // Animate via native CADisplayLink whenever visible on the Overview tab:
        // 60fps when focused, 30fps when visible in background, 0% CPU when hidden/occluded.
        let shouldAnimate = isActive && window != nil
        if shouldAnimate {
            startOrUpdateDisplayLink()
            ensureOrbPulseAnimation(active: true)
        } else {
            stopDisplayLink()
            ensureOrbPulseAnimation(active: false)
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        renderFrame(now: Date().timeIntervalSinceReferenceDate)
        CATransaction.commit()
    }

    private func startOrUpdateDisplayLink() {
        let targetFPS: Float = isFocused ? 60 : 30
        let range = CAFrameRateRange(minimum: 30, maximum: targetFPS, preferred: targetFPS)

        if let link = displayLink {
            link.preferredFrameRateRange = range
            return
        }

        lastFrameWallTime = Date().timeIntervalSinceReferenceDate
        let link = self.displayLink(target: self, selector: #selector(handleDisplayLink(_:)))
        link.preferredFrameRateRange = range
        link.add(to: .main, forMode: .common)
        self.displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        lastFrameWallTime = nil
    }

    private func ensureOrbPulseAnimation(active: Bool) {
        if active {
            guard !orbPulseRunning else { return }
            orbPulseRunning = true

            func makePulseAnimations(phaseOffset: CFTimeInterval) -> (CABasicAnimation, CABasicAnimation) {
                let scale = CABasicAnimation(keyPath: "transform.scale")
                scale.fromValue = 0.92
                scale.toValue = 1.48
                scale.duration = 1.35
                scale.autoreverses = true
                scale.repeatCount = .infinity
                scale.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)

                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0.95
                fade.toValue = 0.25
                fade.duration = 1.35
                fade.autoreverses = true
                fade.repeatCount = .infinity
                fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)

                if phaseOffset != 0 {
                    let start = CACurrentMediaTime() - phaseOffset
                    scale.beginTime = start
                    fade.beginTime = start
                }
                return (scale, fade)
            }

            let (downScale, downFade) = makePulseAnimations(phaseOffset: 0)
            orbHaloLayer.add(downScale, forKey: "orb.pulse.scale")
            orbHaloLayer.add(downFade, forKey: "orb.pulse.opacity")

            // Half-cycle phase offset so upload & download halos breathe organically instead of flashing in lockstep
            let (upScale, upFade) = makePulseAnimations(phaseOffset: 0.675)
            upOrbHaloLayer.add(upScale, forKey: "orb.pulse.scale")
            upOrbHaloLayer.add(upFade, forKey: "orb.pulse.opacity")
        } else if orbPulseRunning {
            orbPulseRunning = false
            orbHaloLayer.removeAnimation(forKey: "orb.pulse.scale")
            orbHaloLayer.removeAnimation(forKey: "orb.pulse.opacity")
            upOrbHaloLayer.removeAnimation(forKey: "orb.pulse.scale")
            upOrbHaloLayer.removeAnimation(forKey: "orb.pulse.opacity")
        }
    }

    @objc private func handleDisplayLink(_ link: CADisplayLink) {
        guard isActive, window != nil else {
            stopDisplayLink()
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        renderFrame(now: Date().timeIntervalSinceReferenceDate)
        CATransaction.commit()
    }

    private func renderFrame(now: TimeInterval) {
        let w = bounds.width
        let h = bounds.height
        guard w > 32, h > 16 else { return }

        let dt: TimeInterval
        if let prev = lastFrameWallTime {
            dt = min(max(now - prev, 1.0 / 240.0), 0.1)
        } else {
            dt = 1.0 / 60.0
        }
        lastFrameWallTime = now

        let tipX = w - rightOrbInset
        let pxPerSec = tipX / CGFloat(windowSeconds)
        let topY = h * 0.12
        let baseY = h * 0.90
        let spanY = max(baseY - topY, 1)

        // Phase-locked continuous display clock sitting ~1.08s behind wall time so both
        // straddling samples around `tipX` are already known -> C1 continuous 60fps glide!
        let idealClock = now - lookaheadDelay
        let viewClock: TimeInterval
        if let latest = history.last?.timestamp {
            let clampedTarget = min(idealClock, latest)
            if let current = displayClock {
                let stepped = current + dt
                let drift = clampedTarget - stepped
                if abs(drift) > 2.5 {
                    viewClock = clampedTarget
                } else {
                    // Gently pull clock to lock phase without visible speed wobbles
                    viewClock = min(stepped + drift * min(1.0, dt * 3.0), latest)
                }
            } else {
                viewClock = clampedTarget
            }
        } else {
            viewClock = idealClock
        }
        displayClock = viewClock

        // Smoothly damped Y-axis peak prevents abrupt vertical jumps when spikes enter/exit
        var targetPeak: Double = 64 * 1024
        let windowCutoff = viewClock - windowSeconds - 2.0
        for sample in history where sample.timestamp >= windowCutoff {
            targetPeak = max(targetPeak, Double(sample.downBytesPerSec), Double(sample.upBytesPerSec))
        }
        targetPeak *= 1.15
        let peakRate = targetPeak > smoothedPeak ? 8.0 : 2.6
        smoothedPeak += (targetPeak - smoothedPeak) * min(1.0, dt * peakRate)
        let peak = max(smoothedPeak, 64 * 1024)

        // Build chronological point stream spanning [viewClock - windowSeconds - 2s, viewClock + 2s]
        let anchorTime = history.last?.timestamp ?? now
        let earliestSampleTime = history.first?.timestamp ?? anchorTime
        let leftTimeBound = viewClock - windowSeconds - 2.5

        var rawSamples: [(time: TimeInterval, down: Double, up: Double)] = []
        rawSamples.reserveCapacity(46)

        // Pad zero baseline points to the left before the first real sample
        var padT = floor(leftTimeBound)
        let firstPadEnd = earliestSampleTime - 0.85
        while padT < firstPadEnd {
            rawSamples.append((padT, 0, 0))
            padT += 1.0
        }

        for s in history where s.timestamp >= leftTimeBound - 1.5 {
            rawSamples.append((s.timestamp, Double(s.downBytesPerSec), Double(s.upBytesPerSec)))
        }

        // Ensure at least one point at or ahead of viewClock when starting up
        if rawSamples.isEmpty {
            rawSamples.append((viewClock - windowSeconds, 0, 0))
            rawSamples.append((viewClock, 0, 0))
        } else if let last = rawSamples.last, last.time < viewClock {
            rawSamples.append((viewClock, last.down, last.up))
        }

        var upPts: [CGPoint] = []
        var downPts: [CGPoint] = []
        upPts.reserveCapacity(rawSamples.count)
        downPts.reserveCapacity(rawSamples.count)

        for sample in rawSamples {
            let x = tipX - CGFloat(viewClock - sample.time) * pxPerSec

            // Continuous wave-phase breath anchored to sample.time (never resets on array shift!)
            let downNorm = min(max(sample.down / peak, 0), 1)
            let downBreath = isActive
                ? (0.045 + 0.016 * sin(now * 2.1 + sample.time * 0.45) + 0.007 * cos(now * 1.05 + sample.time * 0.25))
                : 0.032
            let downEased = pow(downNorm, 0.68) * (1.0 - downBreath) + downBreath
            downPts.append(CGPoint(x: x, y: baseY - CGFloat(downEased) * spanY))

            let upNorm = min(max(sample.up / peak, 0), 1)
            let upBreath = isActive
                ? (0.045 + 0.016 * sin(now * 2.1 + sample.time * 0.45 + 1.9) + 0.007 * cos(now * 1.05 + sample.time * 0.25))
                : 0.032
            let upEased = pow(upNorm, 0.68) * (1.0 - upBreath) + upBreath
            upPts.append(CGPoint(x: x, y: baseY - CGFloat(upEased) * spanY))
        }

        let upTip = applyClippedPaths(points: upPts, clipX: tipX, baseY: h, fillMask: upFillMask, glowLayer: upGlowLayer, strokeMask: upStrokeMask)
        let downTip = applyClippedPaths(points: downPts, clipX: tipX, baseY: h, fillMask: downFillMask, glowLayer: downGlowLayer, strokeMask: downStrokeMask)

        if isActive, let tip = upTip {
            upOrbHaloLayer.isHidden = false
            upOrbCoreLayer.isHidden = false
            upOrbHaloLayer.position = tip
            upOrbCoreLayer.position = tip
        } else {
            upOrbHaloLayer.isHidden = true
            upOrbCoreLayer.isHidden = true
        }

        if isActive, let tip = downTip {
            orbHaloLayer.isHidden = false
            orbCoreLayer.isHidden = false
            orbHaloLayer.position = tip
            orbCoreLayer.position = tip
        } else {
            orbHaloLayer.isHidden = true
            orbCoreLayer.isHidden = true
        }
    }

    /// Builds horizontal-tangent cubic Bezier stroke & fill paths truncated pixel-exactly at `clipX`
    /// using Newton-Raphson + De Casteljau subdivision, returning the exact leading-edge tip point.
    private func applyClippedPaths(
        points: [CGPoint],
        clipX: CGFloat,
        baseY: CGFloat,
        fillMask: CAShapeLayer,
        glowLayer: CAShapeLayer,
        strokeMask: CAShapeLayer
    ) -> CGPoint? {
        guard points.count >= 2 else {
            fillMask.path = nil
            glowLayer.path = nil
            strokeMask.path = nil
            return nil
        }

        let strokePath = CGMutablePath()
        strokePath.move(to: points[0])
        var tipPoint = points[0]

        for i in 1..<points.count {
            let p0 = points[i - 1]
            let p1 = points[i]
            if p0.x >= clipX {
                break
            }

            let midX = (p0.x + p1.x) * 0.5
            let c1 = CGPoint(x: midX, y: p0.y)
            let c2 = CGPoint(x: midX, y: p1.y)

            if p1.x <= clipX {
                strokePath.addCurve(to: p1, control1: c1, control2: c2)
                tipPoint = p1
            } else {
                // Solve B_x(t) = clipX where B_x(t) = p0.x + dx * (1.5t - 1.5t^2 + t^3)
                let dx = max(p1.x - p0.x, 1e-5)
                let u = Double(min(max((clipX - p0.x) / dx, 0), 1))
                var t = u
                for _ in 0..<5 {
                    let f = 1.5 * t - 1.5 * t * t + t * t * t - u
                    let df = 1.5 - 3.0 * t + 3.0 * t * t
                    t = min(max(t - f / max(df, 0.25), 0), 1)
                }
                let cgT = CGFloat(t)
                // De Casteljau subdivision at cgT
                let q0 = Self.lerp(p0, c1, cgT)
                let q1 = Self.lerp(c1, c2, cgT)
                let q2 = Self.lerp(c2, p1, cgT)
                let r0 = Self.lerp(q0, q1, cgT)
                let r1 = Self.lerp(q1, q2, cgT)
                let exactTip = Self.lerp(r0, r1, cgT)

                strokePath.addCurve(to: exactTip, control1: q0, control2: r0)
                tipPoint = exactTip
                break
            }
        }

        let fillPath = strokePath.mutableCopy() ?? CGMutablePath()
        fillPath.addLine(to: CGPoint(x: tipPoint.x, y: baseY))
        fillPath.addLine(to: CGPoint(x: points[0].x, y: baseY))
        fillPath.closeSubpath()

        fillMask.path = fillPath
        glowLayer.path = strokePath
        strokeMask.path = strokePath
        return tipPoint
    }

    @inline(__always)
    private static func lerp(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }
}
