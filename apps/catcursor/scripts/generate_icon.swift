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

    let inset = s * 0.095
    let card = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = card.width * 0.225
    let tilePath = CGPath(roundedRect: card, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Subtle elevation shadow behind icon squircle
    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: -s * 0.018),
        blur: s * 0.034,
        color: NSColor.black.withAlphaComponent(0.32).cgColor
    )
    cg.addPath(tilePath)
    cg.setFillColor(NSColor(red: 0.11, green: 0.11, blue: 0.125, alpha: 1.0).cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Clip to squircle & fill deep obsidian-charcoal matte gradient
    cg.saveGState()
    cg.addPath(tilePath)
    cg.clip()

    let bgColors = [
        NSColor(red: 0.175, green: 0.178, blue: 0.196, alpha: 1.0).cgColor,
        NSColor(red: 0.098, green: 0.100, blue: 0.112, alpha: 1.0).cgColor
    ] as CFArray
    let space = CGColorSpaceCreateDeviceRGB()
    let bgGrad = CGGradient(colorsSpace: space, colors: bgColors, locations: [0.0, 1.0])!
    cg.drawLinearGradient(
        bgGrad,
        start: CGPoint(x: card.midX, y: card.maxY),
        end: CGPoint(x: card.midX, y: card.minY),
        options: []
    )

    // Soft warm amber ambient glow behind the golden yarn ball
    let glowColors = [
        NSColor(red: 0.94, green: 0.72, blue: 0.23, alpha: 0.24).cgColor,
        NSColor(red: 0.94, green: 0.72, blue: 0.23, alpha: 0.0).cgColor
    ] as CFArray
    let glowGrad = CGGradient(colorsSpace: space, colors: glowColors, locations: [0.0, 1.0])!
    let yarnCenter = CGPoint(x: card.minX + card.width * 0.67, y: card.minY + card.height * 0.34)
    cg.drawRadialGradient(
        glowGrad,
        startCenter: yarnCenter,
        startRadius: s * 0.02,
        endCenter: yarnCenter,
        endRadius: card.width * 0.45,
        options: []
    )

    // Trailing golden yarn thread curving toward bottom-left
    let thread = CGMutablePath()
    thread.move(to: CGPoint(x: yarnCenter.x - card.width * 0.06, y: yarnCenter.y - card.height * 0.13))
    thread.addCurve(
        to: CGPoint(x: card.minX + card.width * 0.14, y: card.minY + card.height * 0.16),
        control1: CGPoint(x: card.minX + card.width * 0.45, y: card.minY + card.height * 0.11),
        control2: CGPoint(x: card.minX + card.width * 0.28, y: card.minY + card.height * 0.25)
    )
    cg.setLineCap(.round)
    cg.setLineWidth(max(1.5, card.width * 0.026))
    cg.setStrokeColor(NSColor(red: 0.91, green: 0.71, blue: 0.23, alpha: 0.95).cgColor)
    cg.addPath(thread)
    cg.strokePath()

    // Golden yarn ball
    let yarnR = card.width * 0.165
    let yarnRect = CGRect(x: yarnCenter.x - yarnR, y: yarnCenter.y - yarnR, width: yarnR * 2, height: yarnR * 2)
    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: -s * 0.015),
        blur: s * 0.025,
        color: NSColor.black.withAlphaComponent(0.35).cgColor
    )
    let yarnBallColors = [
        NSColor(red: 0.98, green: 0.81, blue: 0.34, alpha: 1.0).cgColor,
        NSColor(red: 0.86, green: 0.62, blue: 0.14, alpha: 1.0).cgColor
    ] as CFArray
    let yarnGrad = CGGradient(colorsSpace: space, colors: yarnBallColors, locations: [0.0, 1.0])!
    cg.addEllipse(in: yarnRect)
    cg.clip()
    cg.drawRadialGradient(
        yarnGrad,
        startCenter: CGPoint(x: yarnCenter.x - yarnR * 0.3, y: yarnCenter.y + yarnR * 0.3),
        startRadius: yarnR * 0.08,
        endCenter: yarnCenter,
        endRadius: yarnR * 1.15,
        options: [.drawsAfterEndLocation]
    )

    // Yarn strand grooves inside ball
    cg.setStrokeColor(NSColor(red: 0.64, green: 0.43, blue: 0.06, alpha: 0.65).cgColor)
    cg.setLineWidth(max(1.0, yarnR * 0.11))
    for offset in [-0.45, 0.0, 0.45] as [CGFloat] {
        let arc = CGMutablePath()
        arc.move(to: CGPoint(x: yarnCenter.x - yarnR * 1.1, y: yarnCenter.y + yarnR * (offset - 0.35)))
        arc.addQuadCurve(
            to: CGPoint(x: yarnCenter.x + yarnR * 1.1, y: yarnCenter.y + yarnR * (offset + 0.35)),
            control: CGPoint(x: yarnCenter.x, y: yarnCenter.y + yarnR * (offset + 0.32))
        )
        cg.addPath(arc)
        cg.strokePath()
    }
    for offset in [-0.3, 0.28] as [CGFloat] {
        let arc = CGMutablePath()
        arc.move(to: CGPoint(x: yarnCenter.x + yarnR * (offset - 0.32), y: yarnCenter.y - yarnR * 1.1))
        arc.addQuadCurve(
            to: CGPoint(x: yarnCenter.x + yarnR * (offset + 0.32), y: yarnCenter.y + yarnR * 1.1),
            control: CGPoint(x: yarnCenter.x + yarnR * (offset + 0.25), y: yarnCenter.y)
        )
        cg.addPath(arc)
        cg.strokePath()
    }
    cg.restoreGState()

    // Sleek black cat head + ears silhouette (with crisp off-white sticker rim)
    let headCenter = CGPoint(x: card.minX + card.width * 0.42, y: card.minY + card.height * 0.59)
    let headRx = card.width * 0.23
    let headRy = card.height * 0.195

    let catPath = CGMutablePath()
    // Left ear
    catPath.move(to: CGPoint(x: headCenter.x - headRx * 0.86, y: headCenter.y + headRy * 0.25))
    catPath.addLine(to: CGPoint(x: headCenter.x - headRx * 0.92, y: headCenter.y + headRy * 1.48))
    catPath.addLine(to: CGPoint(x: headCenter.x - headRx * 0.16, y: headCenter.y + headRy * 0.88))
    catPath.closeSubpath()

    // Right ear
    catPath.move(to: CGPoint(x: headCenter.x + headRx * 0.86, y: headCenter.y + headRy * 0.25))
    catPath.addLine(to: CGPoint(x: headCenter.x + headRx * 0.92, y: headCenter.y + headRy * 1.48))
    catPath.addLine(to: CGPoint(x: headCenter.x + headRx * 0.16, y: headCenter.y + headRy * 0.88))
    catPath.closeSubpath()

    // Rounded head oval
    catPath.addEllipse(in: CGRect(
        x: headCenter.x - headRx,
        y: headCenter.y - headRy,
        width: headRx * 2,
        height: headRy * 2
    ))

    // Reaching playful paw toward yarn ball
    let pawCenter = CGPoint(x: card.minX + card.width * 0.48, y: card.minY + card.height * 0.34)
    catPath.addEllipse(in: CGRect(
        x: pawCenter.x - card.width * 0.085,
        y: pawCenter.y - card.height * 0.072,
        width: card.width * 0.17,
        height: card.height * 0.144
    ))

    // Crisp sticker rim + deep ink fill
    cg.saveGState()
    cg.setLineJoin(.round)
    cg.setLineCap(.round)
    cg.setLineWidth(max(1.5, card.width * 0.044))
    cg.setStrokeColor(NSColor(red: 0.96, green: 0.96, blue: 0.95, alpha: 0.96).cgColor)
    cg.addPath(catPath)
    cg.strokePath()
    cg.setFillColor(NSColor(red: 0.045, green: 0.047, blue: 0.055, alpha: 1.0).cgColor)
    cg.addPath(catPath)
    cg.fillPath()
    cg.restoreGState()

    // Bright amber cat eyes looking playfully toward the yarn ball
    let eyeY = headCenter.y + headRy * 0.05
    let eyeR = headRx * 0.23
    for dx in [-headRx * 0.36, headRx * 0.38] {
        let ex = headCenter.x + dx
        cg.setFillColor(NSColor(red: 0.93, green: 0.72, blue: 0.22, alpha: 1.0).cgColor)
        cg.fillEllipse(in: CGRect(x: ex - eyeR, y: eyeY - eyeR * 1.05, width: eyeR * 2, height: eyeR * 2.1))
        // Cute specular glint
        let glint = eyeR * 0.36
        cg.setFillColor(NSColor.white.withAlphaComponent(0.9).cgColor)
        cg.fillEllipse(in: CGRect(x: ex + eyeR * 0.18, y: eyeY + eyeR * 0.18, width: glint, height: glint))
    }

    // Tiny crimson laser dot accent at top-right
    let laserCenter = CGPoint(x: card.minX + card.width * 0.77, y: card.minY + card.height * 0.75)
    let laserGlowR = card.width * 0.11
    let laserColors = [
        NSColor(red: 1.0, green: 0.08, blue: 0.12, alpha: 0.75).cgColor,
        NSColor(red: 1.0, green: 0.08, blue: 0.12, alpha: 0.0).cgColor
    ] as CFArray
    let laserGrad = CGGradient(colorsSpace: space, colors: laserColors, locations: [0.0, 1.0])!
    cg.drawRadialGradient(
        laserGrad,
        startCenter: laserCenter,
        startRadius: 0,
        endCenter: laserCenter,
        endRadius: laserGlowR,
        options: []
    )
    let dotR = card.width * 0.036
    cg.setFillColor(NSColor.white.cgColor)
    cg.fillEllipse(in: CGRect(x: laserCenter.x - dotR * 1.25, y: laserCenter.y - dotR * 1.25, width: dotR * 2.5, height: dotR * 2.5))
    cg.setFillColor(NSColor(red: 1.0, green: 0.08, blue: 0.12, alpha: 1.0).cgColor)
    cg.fillEllipse(in: CGRect(x: laserCenter.x - dotR, y: laserCenter.y - dotR, width: dotR * 2, height: dotR * 2))

    // Subtle top rim bevel on squircle
    cg.addPath(tilePath)
    cg.setStrokeColor(NSColor.white.withAlphaComponent(0.10).cgColor)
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
