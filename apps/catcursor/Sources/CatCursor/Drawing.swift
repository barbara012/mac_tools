import AppKit
import JavaScriptCore

enum CatCursorResources {
    static func url(
        forResource name: String,
        withExtension ext: String,
        subdirectory: String? = nil
    ) -> URL? {
        if let url = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: subdirectory) {
            return url
        }
        #if SWIFT_PACKAGE
        // Evaluate Bundle.module only as a fallback (e.g. during `swift test`),
        // never when resources are already bundled inside CatCursor.app/Contents/Resources/.
        if let url = Bundle.module.url(forResource: name, withExtension: ext, subdirectory: subdirectory) {
            return url
        }
        #endif
        return nil
    }
}

// The VM has no host callbacks, file access, DOM or network APIs.
final class Motion {
    private let vm = JSContext()!
    private var update: JSValue?
    private var ball: JSValue?
    private var error: String?

    init() {
        vm.exceptionHandler = { [weak self] _, value in self?.error = value?.toString() }
        for name in ["animals", "yarn", "Geometry"] {
            guard let url = CatCursorResources.url(forResource: name, withExtension: "js"),
                  let source = try? String(contentsOf: url, encoding: .utf8)
            else {
                error = localized("缺少资源 ", "Missing resource ") + name
                return
            }
            vm.evaluateScript(source)
        }
        update = vm.objectForKeyedSubscript("updatePet")
        ball = vm.objectForKeyedSubscript("ballFrame")
    }

    func reset() {
        vm.evaluateScript("reset()")
    }

    // Copy while the typed-array pointer is valid, before making another VM call.
    private func paths(_ result: JSValue?) throws -> [Double] {
        guard error == nil, let result, result.isObject,
              let ref = JSValueToObject(vm.jsGlobalContextRef, result.jsValueRef, nil),
              JSValueGetTypedArrayType(vm.jsGlobalContextRef, ref, nil) == kJSTypedArrayTypeFloat64Array,
              case let capacity = JSObjectGetTypedArrayLength(vm.jsGlobalContextRef, ref, nil),
              capacity >= 5,
              let bytes = JSObjectGetTypedArrayBytesPtr(vm.jsGlobalContextRef, ref, nil)
        else {
            throw NSError(
                domain: "Motion", code: 1,
                userInfo: [
                    NSLocalizedDescriptionKey: error ?? localized("动画数据无效", "Invalid animation data")
                ]
            )
        }
        let start = bytes.assumingMemoryBound(to: Double.self)
        guard start[0] >= 5 && start[0] <= Double(capacity) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return Array(UnsafeBufferPointer(start: start, count: Int(start[0])))
    }

    func next(_ args: [Any]) throws -> ([Double], [Double]) {
        let pet = try paths(update?.call(withArguments: args))
        return (pet, try paths(ball?.call(withArguments: [])))
    }
}

final class Drawing: NSView {
    var commands = [Double]()
    var offset: CGPoint = .zero
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let g = NSGraphicsContext.current?.cgContext else { return }
        g.clear(dirtyRect)
        render(g)
    }

    // The geometry producer and this decoder share a fixed command format.
    func render(_ g: CGContext) {
        guard commands.count > 5 else { return }
        g.saveGState()
        defer { g.restoreGState() }
        if offset.x != 0 || offset.y != 0 {
            g.translateBy(x: offset.x, y: offset.y)
        }
        g.setLineCap(.round)
        g.setLineJoin(.round)
        var path = CGMutablePath()
        var i = 5
        func has(_ count: Int) -> Bool { i + count <= commands.count }
        func read() -> CGFloat {
            defer { i += 1 }
            let v = commands[i]
            return v.isFinite ? CGFloat(v) : 0
        }
        func point() -> CGPoint { CGPoint(x: read(), y: read()) }
        func paint(_ stroke: Bool) {
            let rgb = Int(read())
            let alpha = min(1, max(0, read()))
            let r = CGFloat(rgb >> 16 & 255) / 255
            let b = CGFloat(rgb & 255) / 255
            let green = CGFloat(rgb >> 8 & 255) / 255
            if stroke {
                g.setStrokeColor(red: r, green: green, blue: b, alpha: alpha)
            } else {
                g.setFillColor(red: r, green: green, blue: b, alpha: alpha)
            }
        }
        while i < commands.count {
            let op = Int(read())
            switch op {
            case 1: g.saveGState()
            case 2: g.restoreGState()
            case 3:
                guard has(2) else { return }
                g.translateBy(x: read(), y: read())
            case 4:
                guard has(2) else { return }
                g.scaleBy(x: read(), y: read())
            case 5:
                guard has(1) else { return }
                g.rotate(by: read())
            case 6:
                guard has(6) else { return }
                g.concatenate(
                    CGAffineTransform(a: read(), b: read(), c: read(), d: read(), tx: read(), ty: read())
                )
            case 7: path = CGMutablePath()
            case 8:
                guard has(2) else { return }
                path.move(to: point())
            case 9:
                guard has(2) else { return }
                path.addLine(to: point())
            case 10: path.closeSubpath()
            case 11:
                guard has(4) else { return }
                let control = point()
                path.addQuadCurve(to: point(), control: control)
            case 12:
                guard has(6) else { return }
                let a = point()
                let b = point()
                path.addCurve(to: point(), control1: a, control2: b)
            case 13:
                guard has(6) else { return }
                let center = point()
                let radius = max(0, read())
                let start = read()
                let end = read()
                let backwards = read() != 0
                if abs(end - start) >= 2 * .pi {
                    path.addEllipse(
                        in: CGRect(
                            x: center.x - radius,
                            y: center.y - radius,
                            width: 2 * radius,
                            height: 2 * radius
                        )
                    )
                } else {
                    path.addArc(
                        center: center,
                        radius: radius,
                        startAngle: start,
                        endAngle: end,
                        clockwise: backwards
                    )
                }
            case 14:
                guard has(5) else { return }
                let c = point()
                let w = max(0, read())
                let h = max(0, read())
                let angle = read()
                path.addEllipse(
                    in: CGRect(x: -w, y: -h, width: 2 * w, height: 2 * h),
                    transform: CGAffineTransform(translationX: c.x, y: c.y).rotated(by: angle)
                )
            case 15:
                guard has(1) else { return }
                g.addPath(path)
                g.clip(using: read() == 1 ? .evenOdd : .winding)
            case 16:
                guard has(3) else { return }
                let rule: CGPathFillRule = read() == 1 ? .evenOdd : .winding
                paint(false)
                g.addPath(path)
                g.fillPath(using: rule)
            case 17:
                guard has(3) else { return }
                g.setLineWidth(max(0, read()))
                paint(true)
                g.addPath(path)
                g.strokePath()
            case 18:
                guard has(4) else { return }
                path.addRect(CGRect(x: read(), y: read(), width: read(), height: read()))
            default: return
            }
        }
    }
}
