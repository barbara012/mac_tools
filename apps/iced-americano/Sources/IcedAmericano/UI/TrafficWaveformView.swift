import AppKit
import IcedAmericanoCore
import QuartzCore
import SwiftUI

/// Zero-SwiftUI-layout CoreAnimation GPU dual-channel telemetry ocean waveform.
/// Renders directly via `CAShapeLayer` + `CAGradientLayer` inside a lightweight `NSView`
/// so continuous wave motion NEVER triggers `NSHostingView.layout()`, `AttributeGraph`
/// dirty propagation, or Liquid Glass `FlexCore` recomputation across the window.
struct TrafficWaveformView: NSViewRepresentable {
    let history: [TrafficSample]
    let isActive: Bool
    var isFocused: Bool = true
    var showGrid: Bool = true

    func makeNSView(context: Context) -> WaveformCALayerView {
        let view = WaveformCALayerView()
        view.configure(history: history, isActive: isActive, isFocused: isFocused, showGrid: showGrid)
        return view
    }

    func updateNSView(_ nsView: WaveformCALayerView, context: Context) {
        nsView.configure(history: history, isActive: isActive, isFocused: isFocused, showGrid: showGrid)
    }

    static func dismantleNSView(_ nsView: WaveformCALayerView, coordinator: ()) {
        nsView.teardown()
    }
}

@MainActor
final class WaveformCALayerView: NSView {
    override var isFlipped: Bool { true }

    private let visibleBuckets = 38
    private var history: [TrafficSample] = []
    private var isActive: Bool = false
    private var isFocused: Bool = true
    private var showGrid: Bool = true
    private var lastGridSize: CGSize = .zero

    private nonisolated(unsafe) var frameTimer: DispatchSourceTimer?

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

    private let orbHaloLayer = CALayer()
    private let orbCoreLayer = CALayer()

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
        frameTimer?.cancel()
        frameTimer = nil
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            stopTimer()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            syncTimerAndRender()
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
        stopTimer()
    }

    func configure(history: [TrafficSample], isActive: Bool, isFocused: Bool, showGrid: Bool) {
        self.history = history
        self.isActive = isActive
        self.isFocused = isFocused
        if self.showGrid != showGrid {
            self.showGrid = showGrid
            gridLayer.isHidden = !showGrid
        }
        syncTimerAndRender()
    }

    private func setupLayers() {
        guard let root = self.layer else { return }
        root.masksToBounds = true
        root.backgroundColor = CGColor.clear

        // Subtle architectural telemetry horizon hairlines
        gridLayer.fillColor = nil
        gridLayer.strokeColor = CGColor(red: 1, green: 1, blue: 1, alpha: 0.055)
        gridLayer.lineWidth = 0.75
        gridLayer.lineDashPattern = [3, 5]
        root.addSublayer(gridLayer)

        configureChannelLayers(
            root: root,
            rgb: Self.upRGB,
            strokeWidth: 1.5,
            fillTopAlpha: 0.18,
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
            fillTopAlpha: 0.34,
            fillGradient: downFillGradient,
            fillMask: downFillMask,
            glowLayer: downGlowLayer,
            strokeGradient: downStrokeGradient,
            strokeMask: downStrokeMask
        )

        // Leading-edge glowing telemetry pulse orb
        orbHaloLayer.bounds = CGRect(x: 0, y: 0, width: 18, height: 18)
        orbHaloLayer.cornerRadius = 9
        orbHaloLayer.backgroundColor = CGColor(red: Self.downRGB.r, green: Self.downRGB.g, blue: Self.downRGB.b, alpha: 0.28)
        orbHaloLayer.isHidden = true
        root.addSublayer(orbHaloLayer)

        orbCoreLayer.bounds = CGRect(x: 0, y: 0, width: 7, height: 7)
        orbCoreLayer.cornerRadius = 3.5
        orbCoreLayer.backgroundColor = CGColor(red: 1, green: 1, blue: 1, alpha: 1.0)
        orbCoreLayer.isHidden = true
        root.addSublayer(orbCoreLayer)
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
        // Vertical fill gradient (top -> bottom in flipped coordinates: startPoint y=0, endPoint y=1)
        fillGradient.colors = [
            CGColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: fillTopAlpha),
            CGColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: fillTopAlpha * 0.30),
            CGColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 0.0)
        ]
        fillGradient.startPoint = CGPoint(x: 0.5, y: 0.0)
        fillGradient.endPoint = CGPoint(x: 0.5, y: 1.0)
        fillMask.fillColor = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        fillMask.strokeColor = nil
        fillGradient.mask = fillMask
        root.addSublayer(fillGradient)

        // Soft subtle optical halo beneath main wave line
        glowLayer.fillColor = nil
        glowLayer.strokeColor = CGColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 0.14)
        glowLayer.lineWidth = strokeWidth * 2.4
        glowLayer.lineCap = .round
        glowLayer.lineJoin = .round
        root.addSublayer(glowLayer)

        // Horizontal stroke gradient (calm emerald / amber taper)
        strokeGradient.colors = [
            CGColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 0.35),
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

    private func syncTimerAndRender() {
        // Animate smoothly at 24fps ONLY when window is visible, on Overview tab, AND focused.
        // When window is visible in the background (unfocused), drop to 0 timer wakeups and redraw
        // strictly when a new 1Hz traffic sample arrives!
        let shouldAnimate = isActive && isFocused && window != nil
        if shouldAnimate {
            startTimerIfNeeded()
        } else {
            stopTimer()
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        renderFrame(now: Date().timeIntervalSinceReferenceDate)
        CATransaction.commit()
    }

    private func startTimerIfNeeded() {
        guard frameTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(flags: [], queue: .main)
        // 24fps with 8ms leeway lets macOS coalesce wakeups with Apple Silicon efficiency cores (<0.2% CPU)
        timer.schedule(deadline: .now() + .milliseconds(42), repeating: .milliseconds(42), leeway: .milliseconds(8))
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isActive, self.isFocused, self.window != nil else {
                    self?.stopTimer()
                    return
                }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.renderFrame(now: Date().timeIntervalSinceReferenceDate)
                CATransaction.commit()
            }
        }
        frameTimer = timer
        timer.resume()
    }

    private func stopTimer() {
        frameTimer?.cancel()
        frameTimer = nil
    }

    private func renderFrame(now: TimeInterval) {
        let w = bounds.width
        let h = bounds.height
        guard w > 12, h > 12 else { return }

        let totalSlots = visibleBuckets + 2
        let histCount = history.count
        let histStart = max(0, histCount - totalSlots)
        let padCount = max(0, totalSlots - histCount)
        let latestTime = history.last?.timestamp ?? now
        let subSecond = (isActive && isFocused) ? min(max(now - latestTime, 0), 1.0) : 0.0

        var peak: Double = 64 * 1024
        if histStart < histCount {
            for i in histStart..<histCount {
                let s = history[i]
                peak = max(peak, Double(s.downBytesPerSec), Double(s.upBytesPerSec))
            }
        }
        peak *= 1.15

        let stepX = w / CGFloat(visibleBuckets - 1)
        let shiftX = CGFloat(subSecond) * stepX
        let topY = h * 0.10
        let baseY = h * 0.94
        let spanY = max(baseY - topY, 1)

        var upPts = [CGPoint]()
        var downPts = [CGPoint]()
        upPts.reserveCapacity(totalSlots)
        downPts.reserveCapacity(totalSlots)

        let animateBreath = isActive && isFocused
        for i in 0..<totalSlots {
            let downVal: Double
            let upVal: Double
            if i < padCount {
                downVal = 0
                upVal = 0
            } else {
                let s = history[histStart + (i - padCount)]
                downVal = Double(s.downBytesPerSec)
                upVal = Double(s.upBytesPerSec)
            }

            let x = CGFloat(i) * stepX - shiftX

            let downNorm = min(max(downVal / peak, 0), 1)
            let downBreath = animateBreath
                ? (0.042 + 0.018 * sin(now * 2.3 + Double(i) * 0.45) + 0.008 * cos(now * 1.1 + Double(i) * 0.25))
                : 0.032
            let downEased = pow(downNorm, 0.68) * (1.0 - downBreath) + downBreath
            downPts.append(CGPoint(x: x, y: baseY - CGFloat(downEased) * spanY))

            let upNorm = min(max(upVal / peak, 0), 1)
            let upBreath = animateBreath
                ? (0.042 + 0.018 * sin(now * 2.3 + Double(i) * 0.45 + 1.9) + 0.008 * cos(now * 1.1 + Double(i) * 0.25))
                : 0.032
            let upEased = pow(upNorm, 0.68) * (1.0 - upBreath) + upBreath
            upPts.append(CGPoint(x: x, y: baseY - CGFloat(upEased) * spanY))
        }

        applyPaths(points: upPts, baseY: h, fillMask: upFillMask, glowLayer: upGlowLayer, strokeMask: upStrokeMask)
        applyPaths(points: downPts, baseY: h, fillMask: downFillMask, glowLayer: downGlowLayer, strokeMask: downStrokeMask)

        if isActive, let tip = downPts.last(where: { $0.x <= w - 6 }) {
            orbHaloLayer.isHidden = false
            orbCoreLayer.isHidden = false
            orbHaloLayer.position = tip
            orbCoreLayer.position = tip
        } else {
            orbHaloLayer.isHidden = true
            orbCoreLayer.isHidden = true
        }
    }

    private func applyPaths(
        points: [CGPoint],
        baseY: CGFloat,
        fillMask: CAShapeLayer,
        glowLayer: CAShapeLayer,
        strokeMask: CAShapeLayer
    ) {
        guard points.count >= 2 else {
            fillMask.path = nil
            glowLayer.path = nil
            strokeMask.path = nil
            return
        }

        let strokePath = CGMutablePath()
        strokePath.move(to: points[0])
        for i in 1..<points.count {
            let prev = points[i - 1]
            let curr = points[i]
            let midX = (prev.x + curr.x) * 0.5
            strokePath.addCurve(
                to: curr,
                control1: CGPoint(x: midX, y: prev.y),
                control2: CGPoint(x: midX, y: curr.y)
            )
        }

        let fillPath = strokePath.mutableCopy() ?? CGMutablePath()
        if let last = points.last, let first = points.first {
            fillPath.addLine(to: CGPoint(x: last.x, y: baseY))
            fillPath.addLine(to: CGPoint(x: first.x, y: baseY))
            fillPath.closeSubpath()
        }

        fillMask.path = fillPath
        glowLayer.path = strokePath
        strokeMask.path = strokePath
    }
}
