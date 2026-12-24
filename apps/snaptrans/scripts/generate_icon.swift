#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count >= 3 else {
    fputs("Usage: generate_icon.swift <src_image_path> <output_icns_path> [preview_png_path]\n", stderr)
    exit(1)
}

let srcURL = URL(fileURLWithPath: CommandLine.arguments[1])
let icnsURL = URL(fileURLWithPath: CommandLine.arguments[2])
let previewURL: URL? = CommandLine.arguments.count >= 4 ? URL(fileURLWithPath: CommandLine.arguments[3]) : nil

guard let srcImg = NSImage(contentsOf: srcURL),
      let cgSrc = srcImg.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fputs("Failed to load source icon image at \(srcURL.path)\n", stderr)
    exit(1)
}

func renderIconPNG(size: Int) -> Data? {
    let s = CGFloat(size)
    guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(
              data: nil,
              width: size,
              height: size,
              bitsPerComponent: 8,
              bytesPerRow: 0,
              space: cs,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          ) else { return nil }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high
    ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))

    let inset = s * 0.098
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.224
    let squircle = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Soft Apple-spec drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.014),
        blur: s * 0.034,
        color: CGColor(colorSpace: cs, components: [0, 0, 0, 0.32])!
    )
    ctx.addPath(squircle)
    ctx.setFillColor(CGColor(colorSpace: cs, components: [0.06, 0.08, 0.14, 1.0])!)
    ctx.fillPath()
    ctx.restoreGState()

    // Draw full-bleed source artwork clipped cleanly to squircle
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()
    ctx.draw(cgSrc, in: rect)

    // Subtle luminous glass rim highlight
    ctx.addPath(squircle)
    ctx.setStrokeColor(CGColor(colorSpace: cs, components: [1.0, 1.0, 1.0, 0.16])!)
    ctx.setLineWidth(max(1.0, s * 0.008))
    ctx.strokePath()
    ctx.restoreGState()

    guard let outImg = ctx.makeImage() else { return nil }
    let out = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(out as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
        return nil
    }
    CGImageDestinationAddImage(dest, outImg, nil)
    guard CGImageDestinationFinalize(dest) else { return nil }
    return out as Data
}

// Official modern Apple ICNS PNG chunk tags ONLY (ic11/ic12/ic07/ic13/ic08/ic14/ic09).
// Avoids legacy icp4/icp5/icp6 which macOS 26/27 IconServices misdecodes as raw pixel noise at 32/64px!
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
