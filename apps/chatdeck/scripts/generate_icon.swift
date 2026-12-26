#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output_icns_path>\n", stderr)
    exit(1)
}

let outputURL = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

func renderIcon(pixelSize: Int) -> NSBitmapImageRep {
    let size = CGFloat(pixelSize)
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

    // macOS standard icon inset (~10% padding around squircle)
    let inset = size * 0.095
    let cardRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let cornerRadius = cardRect.width * 0.225

    // Drop shadow behind icon tile
    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: -size * 0.018),
        blur: size * 0.035,
        color: NSColor.black.withAlphaComponent(0.32).cgColor
    )
    let tilePath = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
    cg.addPath(tilePath)
    cg.setFillColor(NSColor(red: 0.11, green: 0.16, blue: 0.34, alpha: 1.0).cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Clip to squircle tile and draw vibrant modern gradient
    cg.saveGState()
    cg.addPath(tilePath)
    cg.clip()

    let colors = [
        NSColor(red: 0.16, green: 0.32, blue: 0.88, alpha: 1.0).cgColor,
        NSColor(red: 0.08, green: 0.58, blue: 0.88, alpha: 1.0).cgColor,
        NSColor(red: 0.09, green: 0.72, blue: 0.65, alpha: 1.0).cgColor
    ] as CFArray
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 0.55, 1.0])!
    cg.drawLinearGradient(
        gradient,
        start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
        end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
        options: []
    )

    // Unified window card inside the icon
    let winMargin = cardRect.width * 0.135
    let winRect = CGRect(
        x: cardRect.minX + winMargin,
        y: cardRect.minY + cardRect.height * 0.17,
        width: cardRect.width - winMargin * 2,
        height: cardRect.height * 0.66
    )
    let winRadius = winRect.width * 0.11
    let winPath = CGPath(roundedRect: winRect, cornerWidth: winRadius, cornerHeight: winRadius, transform: nil)

    // Window shadow
    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: -size * 0.015),
        blur: size * 0.03,
        color: NSColor.black.withAlphaComponent(0.24).cgColor
    )
    cg.addPath(winPath)
    cg.setFillColor(NSColor.white.withAlphaComponent(0.95).cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Clip to inner window
    cg.saveGState()
    cg.addPath(winPath)
    cg.clip()

    // Left sidebar strip inside the window
    let sidebarW = winRect.width * 0.27
    let sidebarRect = CGRect(x: winRect.minX, y: winRect.minY, width: sidebarW, height: winRect.height)
    cg.setFillColor(NSColor(red: 0.90, green: 0.93, blue: 0.98, alpha: 1.0).cgColor)
    cg.fill(sidebarRect)

    // Subtle divider line
    cg.setFillColor(NSColor.black.withAlphaComponent(0.08).cgColor)
    cg.fill(CGRect(x: sidebarRect.maxX - max(1, size * 0.004), y: winRect.minY, width: max(1, size * 0.004), height: winRect.height))

    // 4 colorful mini app tiles in the sidebar representing Telegram, QQ, WeChat, WeCom
    let dotColors: [NSColor] = [
        NSColor(red: 0.16, green: 0.67, blue: 0.93, alpha: 1.0), // Telegram blue
        NSColor(red: 0.16, green: 0.18, blue: 0.24, alpha: 1.0), // QQ slate
        NSColor(red: 0.03, green: 0.76, blue: 0.38, alpha: 1.0), // WeChat green
        NSColor(red: 0.15, green: 0.48, blue: 0.96, alpha: 1.0)  // WeCom blue
    ]
    let dotSize = sidebarW * 0.48
    let dotGap = winRect.height * 0.055
    let totalDotsH = dotSize * 4 + dotGap * 3
    let startY = winRect.midY + totalDotsH / 2 - dotSize

    for i in 0..<4 {
        let dotRect = CGRect(
            x: sidebarRect.midX - dotSize / 2,
            y: startY - CGFloat(i) * (dotSize + dotGap),
            width: dotSize,
            height: dotSize
        )
        let dotPath = CGPath(roundedRect: dotRect, cornerWidth: dotSize * 0.28, cornerHeight: dotSize * 0.28, transform: nil)
        cg.addPath(dotPath)
        cg.setFillColor(dotColors[i].cgColor)
        cg.fillPath()

        // Active pill on first/third icon
        if i == 2 {
            let pillH = dotSize * 0.72
            let pillW = max(1.5, sidebarW * 0.11)
            let pillRect = CGRect(x: sidebarRect.minX + sidebarW * 0.06, y: dotRect.midY - pillH / 2, width: pillW, height: pillH)
            let pillPath = CGPath(roundedRect: pillRect, cornerWidth: pillW / 2, cornerHeight: pillW / 2, transform: nil)
            cg.addPath(pillPath)
            cg.setFillColor(NSColor(red: 0.10, green: 0.45, blue: 0.95, alpha: 1.0).cgColor)
            cg.fillPath()
        }
    }

    // Chat bubbles in the right main stage
    let stageX = sidebarRect.maxX + winRect.width * 0.08
    let stageW = winRect.maxX - stageX - winRect.width * 0.08

    // Incoming bubble (top-left)
    let b1 = CGRect(x: stageX, y: winRect.minY + winRect.height * 0.62, width: stageW * 0.72, height: winRect.height * 0.18)
    let b1Path = CGPath(roundedRect: b1, cornerWidth: b1.height * 0.45, cornerHeight: b1.height * 0.45, transform: nil)
    cg.addPath(b1Path)
    cg.setFillColor(NSColor(red: 0.88, green: 0.91, blue: 0.96, alpha: 1.0).cgColor)
    cg.fillPath()

    // Outgoing bubble (middle-right, vibrant blue/teal)
    let b2W = stageW * 0.74
    let b2 = CGRect(x: stageX + stageW - b2W, y: winRect.minY + winRect.height * 0.37, width: b2W, height: winRect.height * 0.18)
    let b2Path = CGPath(roundedRect: b2, cornerWidth: b2.height * 0.45, cornerHeight: b2.height * 0.45, transform: nil)
    cg.addPath(b2Path)
    cg.setFillColor(NSColor(red: 0.12, green: 0.54, blue: 0.96, alpha: 1.0).cgColor)
    cg.fillPath()

    // Second incoming bubble (bottom-left)
    let b3 = CGRect(x: stageX, y: winRect.minY + winRect.height * 0.14, width: stageW * 0.56, height: winRect.height * 0.16)
    let b3Path = CGPath(roundedRect: b3, cornerWidth: b3.height * 0.45, cornerHeight: b3.height * 0.45, transform: nil)
    cg.addPath(b3Path)
    cg.setFillColor(NSColor(red: 0.12, green: 0.76, blue: 0.50, alpha: 0.88).cgColor)
    cg.fillPath()

    cg.restoreGState() // end inner window clip

    // Subtle inner highlight ring around tile
    cg.addPath(tilePath)
    cg.setStrokeColor(NSColor.white.withAlphaComponent(0.25).cgColor)
    cg.setLineWidth(max(1.0, size * 0.012))
    cg.strokePath()

    cg.restoreGState() // end tile clip
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

// Official modern Apple ICNS PNG chunk types (avoid legacy icp4/icp5/icp6 which render as static on macOS 26/27)
let chunks: [(String, Int)] = [
    ("ic11", 32),   // 16x16@2x
    ("ic12", 64),   // 32x32@2x
    ("ic07", 128),  // 128x128
    ("ic13", 256),  // 128x128@2x
    ("ic08", 256),  // 256x256
    ("ic14", 512),  // 256x256@2x
    ("ic09", 512),  // 512x512
    ("ic10", 1024)  // 512x512@2x
]

var body = Data()
var cachedPNG: [Int: Data] = [:]

for (fourCC, px) in chunks {
    let pngData: Data
    if let existing = cachedPNG[px] {
        pngData = existing
    } else {
        let rep = renderIcon(pixelSize: px)
        guard let encoded = rep.representation(using: .png, properties: [:]) else {
            fputs("Failed to render \(px)px icon\n", stderr)
            exit(1)
        }
        cachedPNG[px] = encoded
        pngData = encoded
    }

    var chunkLength = UInt32(8 + pngData.count).bigEndian
    body.append(fourCC.data(using: .ascii)!)
    body.append(Data(bytes: &chunkLength, count: 4))
    body.append(pngData)
}

var icnsData = Data()
icnsData.append("icns".data(using: .ascii)!)
var totalLength = UInt32(8 + body.count).bigEndian
icnsData.append(Data(bytes: &totalLength, count: 4))
icnsData.append(body)

try icnsData.write(to: outputURL)
print("Generated ICNS at \(outputURL.path) (\(icnsData.count) bytes)")
