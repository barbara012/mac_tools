#!/usr/bin/env swift
import AppKit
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
        color: CGColor(colorSpace: colorSpace, components: [0, 0, 0, 0.34])!
    )
    ctx.addPath(squircle)
    ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.05, 0.14, 0.34, 1.0])!)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    // Deep Cobalt -> Glacial Electric Blue spatial gradient
    let bgColors = [
        CGColor(colorSpace: colorSpace, components: [0.06, 0.42, 0.96, 1.0])!,
        CGColor(colorSpace: colorSpace, components: [0.04, 0.24, 0.66, 1.0])!,
        CGColor(colorSpace: colorSpace, components: [0.04, 0.11, 0.28, 1.0])!
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: rect.minX, y: rect.maxY),
            end: CGPoint(x: rect.maxX, y: rect.minY),
            options: []
        )
    }

    // Subtle cyan radial glow
    let auraColors = [
        CGColor(colorSpace: colorSpace, components: [0.22, 0.88, 1.0, 0.36])!,
        CGColor(colorSpace: colorSpace, components: [0.22, 0.88, 1.0, 0.0])!
    ] as CFArray
    if let aura = CGGradient(colorsSpace: colorSpace, colors: auraColors, locations: [0.0, 1.0]) {
        let center = CGPoint(x: s * 0.34, y: s * 0.68)
        ctx.drawRadialGradient(aura, startCenter: center, startRadius: 0, endCenter: center, endRadius: s * 0.44, options: [])
    }

    // Precision screenshot viewfinder corner brackets (white translucent)
    let vfInset = s * 0.225
    let vfRect = CGRect(x: vfInset, y: vfInset, width: s - vfInset * 2, height: s - vfInset * 2)
    let arm = s * 0.11
    let cornerR = s * 0.045
    let strokeW = max(1.5, s * 0.032)

    ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 0.92])!)
    ctx.setLineWidth(strokeW)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    func drawCorner(x: CGFloat, y: CGFloat, dx: CGFloat, dy: CGFloat) {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: x + dx * arm, y: y))
        p.addArc(tangent1End: CGPoint(x: x, y: y), tangent2End: CGPoint(x: x, y: y + dy * arm), radius: cornerR)
        p.addLine(to: CGPoint(x: x, y: y + dy * arm))
        ctx.addPath(p)
        ctx.strokePath()
    }
    drawCorner(x: vfRect.minX, y: vfRect.maxY, dx: 1, dy: -1)
    drawCorner(x: vfRect.maxX, y: vfRect.maxY, dx: -1, dy: -1)
    drawCorner(x: vfRect.minX, y: vfRect.minY, dx: 1, dy: 1)
    drawCorner(x: vfRect.maxX, y: vfRect.minY, dx: -1, dy: 1)

    // Center crisp bilingual glyph "文" (top-left) -> "A" (bottom-right) rendered via NSGraphicsContext
    NSGraphicsContext.saveGraphicsState()
    let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.current = nsCtx

    let zhFont = NSFont.systemFont(ofSize: s * 0.24, weight: .bold)
    let zhAttrs: [NSAttributedString.Key: Any] = [
        .font: zhFont,
        .foregroundColor: NSColor.white
    ]
    let zhStr = NSAttributedString(string: "文", attributes: zhAttrs)
    let zhSize = zhStr.size()
    zhStr.draw(at: CGPoint(x: s * 0.405 - zhSize.width * 0.5, y: s * 0.565 - zhSize.height * 0.5))

    let enFont = NSFont.systemFont(ofSize: s * 0.23, weight: .heavy)
    let enAttrs: [NSAttributedString.Key: Any] = [
        .font: enFont,
        .foregroundColor: NSColor(calibratedRed: 0.48, green: 0.96, blue: 1.0, alpha: 1.0)
    ]
    let enStr = NSAttributedString(string: "A", attributes: enAttrs)
    let enSize = enStr.size()
    enStr.draw(at: CGPoint(x: s * 0.61 - enSize.width * 0.5, y: s * 0.415 - enSize.height * 0.5))

    NSGraphicsContext.restoreGraphicsState()

    // Subtle glass rim highlight
    ctx.addPath(squircle)
    ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 0.22])!)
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

let entries: [(String, Int)] = [
    ("icp4", 16),
    ("icp5", 32),
    ("icp6", 64),
    ("ic07", 128),
    ("ic08", 256),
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
