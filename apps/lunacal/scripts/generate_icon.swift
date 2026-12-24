#!/usr/bin/env swift
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output_icns_path> [preview_png_path]\n", stderr)
    exit(1)
}

let icnsURL = URL(fileURLWithPath: CommandLine.arguments[1])
let previewURL: URL? = CommandLine.arguments.count >= 3 ? URL(fileURLWithPath: CommandLine.arguments[2]) : nil

func renderIconPNG(size: Int) -> Data? {
    let s = CGFloat(size)
    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(
              data: nil,
              width: size,
              height: size,
              bitsPerComponent: 8,
              bytesPerRow: 0,
              space: colorSpace,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          ) else { return nil }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    let inset = s * 0.095
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.225
    let squircle = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Soft outer drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.018),
        blur: s * 0.04,
        color: CGColor(colorSpace: colorSpace, components: [0, 0, 0, 0.35])!
    )
    ctx.addPath(squircle)
    ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.08, 0.09, 0.13, 1.0])!)
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    // Deep midnight obsidian gradient
    let bgColors = [
        CGColor(colorSpace: colorSpace, components: [0.16, 0.17, 0.23, 1.0])!,
        CGColor(colorSpace: colorSpace, components: [0.09, 0.10, 0.14, 1.0])!,
        CGColor(colorSpace: colorSpace, components: [0.05, 0.06, 0.09, 1.0])!
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: rect.minX, y: rect.maxY),
            end: CGPoint(x: rect.maxX, y: rect.minY),
            options: []
        )
    }

    // Subtle warm moonlight aura behind the crescent
    let auraColors = [
        CGColor(colorSpace: colorSpace, components: [1.0, 0.80, 0.18, 0.24])!,
        CGColor(colorSpace: colorSpace, components: [1.0, 0.72, 0.12, 0.0])!
    ] as CFArray
    if let aura = CGGradient(colorsSpace: colorSpace, colors: auraColors, locations: [0.0, 1.0]) {
        let center = CGPoint(x: s * 0.48, y: s * 0.48)
        ctx.drawRadialGradient(aura, startCenter: center, startRadius: 0, endCenter: center, endRadius: s * 0.42, options: [])
    }

    // Crescent moon rendered into an offscreen mask/layer for razor-sharp cutout
    ctx.saveGState()
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)

    let outerR = s * 0.285
    let outerCenter = CGPoint(x: s * 0.49, y: s * 0.49)
    let outerRect = CGRect(x: outerCenter.x - outerR, y: outerCenter.y - outerR, width: outerR * 2, height: outerR * 2)

    ctx.saveGState()
    ctx.addEllipse(in: outerRect)
    ctx.clip()

    let moonColors = [
        CGColor(colorSpace: colorSpace, components: [1.00, 0.93, 0.42, 1.0])!,
        CGColor(colorSpace: colorSpace, components: [0.99, 0.78, 0.12, 1.0])!,
        CGColor(colorSpace: colorSpace, components: [0.92, 0.58, 0.04, 1.0])!
    ] as CFArray
    if let moonGrad = CGGradient(colorsSpace: colorSpace, colors: moonColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            moonGrad,
            start: CGPoint(x: outerRect.minX, y: outerRect.maxY),
            end: CGPoint(x: outerRect.maxX, y: outerRect.minY),
            options: []
        )
    }

    // Subtle craters on the moon
    ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.95, 0.85, 0.28, 0.55])!)
    ctx.fillEllipse(in: CGRect(x: s * 0.30, y: s * 0.44, width: s * 0.055, height: s * 0.055))
    ctx.fillEllipse(in: CGRect(x: s * 0.39, y: s * 0.31, width: s * 0.038, height: s * 0.038))
    ctx.fillEllipse(in: CGRect(x: s * 0.56, y: s * 0.26, width: s * 0.075, height: s * 0.075))
    ctx.restoreGState()

    // Cutout inner circle to form the crescent
    ctx.setBlendMode(.clear)
    let cutR = s * 0.245
    let cutCenter = CGPoint(x: s * 0.61, y: s * 0.60)
    ctx.fillEllipse(in: CGRect(x: cutCenter.x - cutR, y: cutCenter.y - cutR, width: cutR * 2, height: cutR * 2))

    ctx.endTransparencyLayer()
    ctx.restoreGState()

    // Crisp 4-point star accent in top-right curve
    func drawStar(cx: CGFloat, cy: CGFloat, r: CGFloat, alpha: CGFloat) {
        let p = CGMutablePath()
        let inner = r * 0.28
        p.move(to: CGPoint(x: cx, y: cy + r))
        p.addQuadCurve(to: CGPoint(x: cx + r, y: cy), control: CGPoint(x: cx + inner, y: cy + inner))
        p.addQuadCurve(to: CGPoint(x: cx, y: cy - r), control: CGPoint(x: cx + inner, y: cy - inner))
        p.addQuadCurve(to: CGPoint(x: cx - r, y: cy), control: CGPoint(x: cx - inner, y: cy - inner))
        p.addQuadCurve(to: CGPoint(x: cx, y: cy + r), control: CGPoint(x: cx - inner, y: cy + inner))
        p.closeSubpath()
        ctx.addPath(p)
        ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [1.0, 0.94, 0.62, alpha])!)
        ctx.fillPath()
    }

    drawStar(cx: s * 0.61, cy: s * 0.59, r: s * 0.075, alpha: 0.96)
    drawStar(cx: s * 0.72, cy: s * 0.72, r: s * 0.038, alpha: 0.72)

    // Subtle glass rim highlight
    ctx.addPath(squircle)
    ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 0.14])!)
    ctx.setLineWidth(max(1.0, s * 0.008))
    ctx.strokePath()

    ctx.restoreGState()

    guard let image = ctx.makeImage() else { return nil }
    let out = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(out as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
        return nil
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { return nil }
    return out as Data
}

// Assemble macOS .icns container using official modern Apple PNG chunk tags (ic11/ic12/ic07/ic13/ic08/ic14/ic09).
// Avoids legacy icp4/icp5/icp6 which macOS 26/27 IconServices misdecodes as raw pixel noise at 32/64px.
let entries: [(String, Int)] = [
    ("ic11", 32),
    ("ic12", 64),
    ("ic07", 128),
    ("ic13", 256),
    ("ic08", 256),
    ("ic14", 512),
    ("ic09", 512)
]

var pngBySize: [Int: Data] = [:]
for px in Set(entries.map(\.1)).sorted() {
    guard let png = renderIconPNG(size: px) else {
        fputs("Failed to render \(px)px icon\n", stderr)
        exit(1)
    }
    pngBySize[px] = png
    if px == 512, let previewURL {
        try png.write(to: previewURL)
    }
}

var body = Data()
for (fourCC, px) in entries {
    guard let png = pngBySize[px] else { continue }
    body.append(contentsOf: fourCC.utf8)
    var chunkLen = UInt32(png.count + 8).bigEndian
    withUnsafeBytes(of: &chunkLen) { body.append(contentsOf: $0) }
    body.append(png)
}

var icns = Data("icns".utf8)
var totalLen = UInt32(body.count + 8).bigEndian
withUnsafeBytes(of: &totalLen) { icns.append(contentsOf: $0) }
icns.append(body)
try icns.write(to: icnsURL)

