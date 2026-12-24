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

    // Soft drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.018),
        blur: s * 0.04,
        color: CGColor(colorSpace: colorSpace, components: [0, 0, 0, 0.28])!
    )
    ctx.addPath(squircle)
    ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.04, 0.14, 0.26, 1.0])!)
    ctx.fillPath()
    ctx.restoreGState()

    // Clip inside squircle
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    // Ocean-cyan to deep cobalt gradient
    let bgColors = [
        CGColor(colorSpace: colorSpace, components: [0.02, 0.80, 0.86, 1.0])!,
        CGColor(colorSpace: colorSpace, components: [0.04, 0.50, 0.96, 1.0])!,
        CGColor(colorSpace: colorSpace, components: [0.10, 0.18, 0.56, 1.0])!
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.52, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: rect.minX, y: rect.maxY),
            end: CGPoint(x: rect.maxX, y: rect.minY),
            options: []
        )
    }

    // Top-left glass specular highlight
    let glowColors = [
        CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 0.34])!,
        CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 0.0])!
    ] as CFArray
    if let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            glow,
            startCenter: CGPoint(x: rect.minX + rect.width * 0.26, y: rect.maxY - rect.height * 0.20),
            startRadius: 0,
            endCenter: CGPoint(x: rect.minX + rect.width * 0.26, y: rect.maxY - rect.height * 0.20),
            endRadius: rect.width * 0.65,
            options: []
        )
    }

    let cx = s / 2.0
    let cy = s / 2.0
    let ringRadius = rect.width * 0.31
    let ringWidth = rect.width * 0.088

    // Outer translucent track ring
    ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [1, 1, 1, 0.22])!)
    ctx.setLineWidth(ringWidth)
    ctx.addArc(center: CGPoint(x: cx, y: cy), radius: ringRadius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.strokePath()

    // Active luminous mint-white storage gauge arc
    ctx.saveGState()
    ctx.setLineCap(.round)
    ctx.setLineWidth(ringWidth)
    ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [0.90, 1.0, 0.98, 0.96])!)
    ctx.addArc(
        center: CGPoint(x: cx, y: cy),
        radius: ringRadius,
        startAngle: .pi * 0.5,
        endAngle: .pi * 0.5 - .pi * 1.48,
        clockwise: true
    )
    ctx.strokePath()
    ctx.restoreGState()

    func drawSparkle(center: CGPoint, outerR: CGFloat, innerR: CGFloat, alpha: CGFloat) {
        let p = CGMutablePath()
        for i in 0..<8 {
            let angle = CGFloat(i) * (.pi / 4.0)
            let r = (i % 2 == 0) ? outerR : innerR
            let pt = CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
        ctx.addPath(p)
        ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [1, 1, 1, alpha])!)
        ctx.fillPath()
    }

    drawSparkle(center: CGPoint(x: cx, y: cy), outerR: rect.width * 0.165, innerR: rect.width * 0.045, alpha: 0.98)
    drawSparkle(center: CGPoint(x: cx + rect.width * 0.19, y: cy + rect.height * 0.19), outerR: rect.width * 0.068, innerR: rect.width * 0.02, alpha: 0.88)

    // Subtle glass rim
    ctx.addPath(squircle)
    ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [1, 1, 1, 0.25])!)
    ctx.setLineWidth(max(1.0, s * 0.008))
    ctx.strokePath()
    ctx.restoreGState()

    guard let cgImage = ctx.makeImage() else { return nil }
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
        return nil
    }
    CGImageDestinationAddImage(dest, cgImage, nil)
    guard CGImageDestinationFinalize(dest) else { return nil }
    return data as Data
}

// Official modern Apple ICNS PNG chunk table (avoids legacy icp4/icp5/icp6 corrupted in macOS 26/27 IconServices)
let entries: [(osType: String, px: Int)] = [
    ("ic11", 32),
    ("ic12", 64),
    ("ic07", 128),
    ("ic13", 256),
    ("ic08", 256),
    ("ic14", 512),
    ("ic09", 512)
]

var pngCache: [Int: Data] = [:]
var body = Data()

func appendUInt32BE(_ value: UInt32, to data: inout Data) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

for entry in entries {
    let png: Data
    if let cached = pngCache[entry.px] {
        png = cached
    } else if let rendered = renderIconPNG(size: entry.px) {
        pngCache[entry.px] = rendered
        png = rendered
    } else {
        fputs("Failed to render \(entry.px)px icon\n", stderr)
        exit(1)
    }

    body.append(contentsOf: entry.osType.utf8)
    appendUInt32BE(UInt32(8 + png.count), to: &body)
    body.append(png)
}

var icns = Data("icns".utf8)
appendUInt32BE(UInt32(8 + body.count), to: &icns)
icns.append(body)

try FileManager.default.createDirectory(at: icnsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
try icns.write(to: icnsURL)

if let previewURL, let png512 = pngCache[512] {
    try png512.write(to: previewURL)
}
print("Generated multi-resolution ICNS at \(icnsURL.path) (\(icns.count) bytes)")
