#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output_icns_path>\n", stderr)
    exit(1)
}

let outputURL = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(
    at: outputURL.deletingLastPathComponent(),
    withIntermediateDirectories: true
)

func renderIcon(pixelSize: Int) -> NSBitmapImageRep {
    let s = CGFloat(pixelSize)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!

    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext

    cg.setAllowsAntialiasing(true)
    cg.setShouldAntialias(true)

    let space = CGColorSpaceCreateDeviceRGB()
    let inset = s * 0.095
    let card = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = card.width * 0.225
    let tilePath = CGPath(roundedRect: card, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // 1. Subtle elevation shadow behind icon squircle
    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: -s * 0.018),
        blur: s * 0.034,
        color: NSColor.black.withAlphaComponent(0.32).cgColor
    )
    cg.addPath(tilePath)
    cg.setFillColor(NSColor(red: 0.10, green: 0.105, blue: 0.12, alpha: 1.0).cgColor)
    cg.fillPath()
    cg.restoreGState()

    // 2. Clip to squircle & fill deep Apple Pro obsidian-charcoal matte gradient
    cg.saveGState()
    cg.addPath(tilePath)
    cg.clip()

    let bgColors = [
        NSColor(red: 0.165, green: 0.175, blue: 0.192, alpha: 1.0).cgColor,
        NSColor(red: 0.082, green: 0.088, blue: 0.100, alpha: 1.0).cgColor
    ] as CFArray
    let bgGrad = CGGradient(colorsSpace: space, colors: bgColors, locations: [0.0, 1.0])!
    cg.drawLinearGradient(
        bgGrad,
        start: CGPoint(x: card.midX, y: card.maxY),
        end: CGPoint(x: card.midX, y: card.minY),
        options: []
    )

    // Soft emerald studio glow emanating from bottom-left active highlight
    let glowCenter = CGPoint(x: card.minX + card.width * 0.34, y: card.minY + card.height * 0.28)
    let glowColors = [
        NSColor(red: 0.188, green: 0.820, blue: 0.345, alpha: 0.28).cgColor,
        NSColor(red: 0.188, green: 0.820, blue: 0.345, alpha: 0.0).cgColor
    ] as CFArray
    let glowGrad = CGGradient(colorsSpace: space, colors: glowColors, locations: [0.0, 1.0])!
    cg.drawRadialGradient(
        glowGrad,
        startCenter: glowCenter,
        startRadius: s * 0.02,
        endCenter: glowCenter,
        endRadius: card.width * 0.56,
        options: []
    )

    // 3. Sculpted keycap block (upper focal motif — pure vector, crisp at all sizes)
    let keyW = card.width * 0.52
    let keyH = card.height * 0.44
    let keyRect = CGRect(
        x: card.midX - keyW * 0.5,
        y: card.minY + card.height * 0.415,
        width: keyW,
        height: keyH
    )
    let keyCorner = keyW * 0.22
    let keyPath = CGPath(roundedRect: keyRect, cornerWidth: keyCorner, cornerHeight: keyCorner, transform: nil)

    // Keycap base drop shadow
    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: -s * 0.026),
        blur: s * 0.036,
        color: NSColor.black.withAlphaComponent(0.42).cgColor
    )
    cg.addPath(keyPath)
    cg.setFillColor(NSColor(red: 0.88, green: 0.89, blue: 0.91, alpha: 1.0).cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Keycap metallic pearl gradient face
    cg.saveGState()
    cg.addPath(keyPath)
    cg.clip()
    let keyColors = [
        NSColor(red: 0.99, green: 0.995, blue: 1.0, alpha: 1.0).cgColor,
        NSColor(red: 0.89, green: 0.905, blue: 0.925, alpha: 1.0).cgColor
    ] as CFArray
    let keyGrad = CGGradient(colorsSpace: space, colors: keyColors, locations: [0.0, 1.0])!
    cg.drawLinearGradient(
        keyGrad,
        start: CGPoint(x: keyRect.midX, y: keyRect.maxY),
        end: CGPoint(x: keyRect.midX, y: keyRect.minY),
        options: []
    )
    // Subtle inner keycap dish surface
    let dishInsetX = keyW * 0.085
    let dishInsetY = keyH * 0.10
    let dishRect = CGRect(
        x: keyRect.minX + dishInsetX,
        y: keyRect.minY + dishInsetY * 1.15,
        width: keyW - dishInsetX * 2,
        height: keyH - dishInsetY * 2.0
    )
    let dishPath = CGPath(roundedRect: dishRect, cornerWidth: keyCorner * 0.65, cornerHeight: keyCorner * 0.65, transform: nil)
    cg.addPath(dishPath)
    cg.setFillColor(NSColor(red: 0.975, green: 0.980, blue: 0.988, alpha: 1.0).cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Pure-vector crisp Chinese "中" glyph centered on keycap (zero font dependency!)
    let gx = dishRect.midX
    let gy = dishRect.midY
    let boxW = dishRect.width * 0.50
    let boxH = dishRect.height * 0.36
    let strokeW = max(1.5, keyW * 0.072)

    cg.saveGState()
    cg.setStrokeColor(NSColor(red: 0.10, green: 0.115, blue: 0.135, alpha: 1.0).cgColor)
    cg.setLineWidth(strokeW)
    cg.setLineCap(.round)
    cg.setLineJoin(.round)

    // Outer mouth rectangle of "中"
    let mouthRect = CGRect(
        x: gx - boxW * 0.5,
        y: gy - boxH * 0.44,
        width: boxW,
        height: boxH
    )
    let mouthPath = CGPath(roundedRect: mouthRect, cornerWidth: strokeW * 0.55, cornerHeight: strokeW * 0.55, transform: nil)
    cg.addPath(mouthPath)
    cg.strokePath()

    // Center vertical spine of "中" with subtle emerald accent tip
    let spine = CGMutablePath()
    spine.move(to: CGPoint(x: gx, y: gy + boxH * 0.86))
    spine.addLine(to: CGPoint(x: gx, y: gy - boxH * 0.88))
    cg.addPath(spine)
    cg.strokePath()
    cg.restoreGState()

    // 4. Floating Squirrel Candidate Bar pill (lower focal motif)
    let barW = card.width * 0.78
    let barH = card.height * 0.215
    let barRect = CGRect(
        x: card.midX - barW * 0.5,
        y: card.minY + card.height * 0.145,
        width: barW,
        height: barH
    )
    let barRadius = barH * 0.38
    let barPath = CGPath(roundedRect: barRect, cornerWidth: barRadius, cornerHeight: barRadius, transform: nil)

    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: -s * 0.020),
        blur: s * 0.032,
        color: NSColor.black.withAlphaComponent(0.45).cgColor
    )
    cg.addPath(barPath)
    cg.setFillColor(NSColor(red: 0.155, green: 0.162, blue: 0.180, alpha: 1.0).cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Candidate bar border hairline
    cg.addPath(barPath)
    cg.setStrokeColor(NSColor.white.withAlphaComponent(0.14).cgColor)
    cg.setLineWidth(max(1.0, s * 0.006))
    cg.strokePath()

    // Candidate pill #1 (Highlighted active Emerald capsule)
    let pad = barH * 0.16
    let innerH = barH - pad * 2
    let activeW = barW * 0.38
    let activeRect = CGRect(x: barRect.minX + pad, y: barRect.minY + pad, width: activeW, height: innerH)
    let activeRadius = innerH * 0.34
    let activePath = CGPath(roundedRect: activeRect, cornerWidth: activeRadius, cornerHeight: activeRadius, transform: nil)

    cg.saveGState()
    cg.addPath(activePath)
    cg.clip()
    let emeraldColors = [
        NSColor(red: 0.205, green: 0.840, blue: 0.375, alpha: 1.0).cgColor,
        NSColor(red: 0.145, green: 0.690, blue: 0.305, alpha: 1.0).cgColor
    ] as CFArray
    let emeraldGrad = CGGradient(colorsSpace: space, colors: emeraldColors, locations: [0.0, 1.0])!
    cg.drawLinearGradient(
        emeraldGrad,
        start: CGPoint(x: activeRect.midX, y: activeRect.maxY),
        end: CGPoint(x: activeRect.midX, y: activeRect.minY),
        options: []
    )
    cg.restoreGState()

    // Crisp white glyph bars inside highlighted candidate #1
    let dotR = innerH * 0.15
    cg.setFillColor(NSColor.white.withAlphaComponent(0.88).cgColor)
    cg.fillEllipse(in: CGRect(
        x: activeRect.minX + innerH * 0.24,
        y: activeRect.midY - dotR,
        width: dotR * 2,
        height: dotR * 2
    ))
    let bar1Rect = CGRect(
        x: activeRect.minX + innerH * 0.64,
        y: activeRect.midY - innerH * 0.16,
        width: activeRect.width - innerH * 0.88,
        height: innerH * 0.32
    )
    cg.addPath(CGPath(roundedRect: bar1Rect, cornerWidth: bar1Rect.height * 0.5, cornerHeight: bar1Rect.height * 0.5, transform: nil))
    cg.setFillColor(NSColor.white.cgColor)
    cg.fillPath()

    // Candidate #2 and #3 subtle muted bars
    let remX = activeRect.maxX + pad * 1.15
    let slot2W = barW * 0.23
    let slot2Rect = CGRect(
        x: remX,
        y: barRect.midY - innerH * 0.15,
        width: slot2W,
        height: innerH * 0.30
    )
    cg.addPath(CGPath(roundedRect: slot2Rect, cornerWidth: slot2Rect.height * 0.5, cornerHeight: slot2Rect.height * 0.5, transform: nil))
    cg.setFillColor(NSColor.white.withAlphaComponent(0.45).cgColor)
    cg.fillPath()

    let slot3X = slot2Rect.maxX + pad * 1.15
    let slot3W = max(innerH * 0.3, barRect.maxX - pad * 1.3 - slot3X)
    let slot3Rect = CGRect(
        x: slot3X,
        y: barRect.midY - innerH * 0.15,
        width: slot3W,
        height: innerH * 0.30
    )
    cg.addPath(CGPath(roundedRect: slot3Rect, cornerWidth: slot3Rect.height * 0.5, cornerHeight: slot3Rect.height * 0.5, transform: nil))
    cg.setFillColor(NSColor.white.withAlphaComponent(0.24).cgColor)
    cg.fillPath()

    // 5. Subtle specular top rim bevel on squircle
    cg.addPath(tilePath)
    cg.setStrokeColor(NSColor.white.withAlphaComponent(0.11).cgColor)
    cg.setLineWidth(max(1.0, s * 0.008))
    cg.strokePath()

    cg.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let iconTypes: [(String, Int)] = [
    ("icp4", 16),
    ("icp5", 32),
    ("icp6", 64),
    ("ic07", 128),
    ("ic08", 256),
    ("ic09", 512),
    ("ic10", 1024)
]

var chunks = Data()
for (fourCC, px) in iconTypes {
    let rep = renderIcon(pixelSize: px)
    guard let png = rep.representation(using: .png, properties: [:]) else {
        fputs("Failed to encode PNG for size \(px)\n", stderr)
        exit(1)
    }
    var typeBytes = Data(fourCC.utf8)
    var len = UInt32(8 + png.count).bigEndian
    typeBytes.append(Data(bytes: &len, count: 4))
    chunks.append(typeBytes)
    chunks.append(png)
}

var icns = Data("icns".utf8)
var totalLen = UInt32(8 + chunks.count).bigEndian
icns.append(Data(bytes: &totalLen, count: 4))
icns.append(chunks)

try icns.write(to: outputURL)
print("Generated multi-resolution ICNS at \(outputURL.path) (\(icns.count) bytes)")
