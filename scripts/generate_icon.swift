#!/usr/bin/env swift
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output_icns_path> | --png <output_png_path> [size]\n", stderr)
    exit(1)
}

let isPNGMode = CommandLine.arguments[1] == "--png"
if isPNGMode && CommandLine.arguments.count < 3 {
    fputs("Usage: generate_icon.swift --png <output_png_path> [size]\n", stderr)
    exit(1)
}

func renderIcon(size: Int) -> CGImage {
    let s = CGFloat(size)
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // macOS squircle padding (~10% inset)
    let pad = s * 0.095
    let cardRect = CGRect(x: pad, y: pad, width: s - pad * 2, height: s - pad * 2)
    let radius = cardRect.width * 0.225

    // Subtle outer shadow
    ctx.saveGState()
    let bgPath = CGPath(roundedRect: cardRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.addPath(bgPath)
    ctx.clip()

    // Deep refined emerald-forest gradient
    let colors = [
        CGColor(red: 0.16, green: 0.48, blue: 0.35, alpha: 1.0),
        CGColor(red: 0.09, green: 0.30, blue: 0.22, alpha: 1.0)
    ] as CFArray
    let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        grad,
        start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
        end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
        options: []
    )

    // Subtle warm top highlight
    let highlight = CGGradient(
        colorsSpace: cs,
        colors: [
            CGColor(red: 1, green: 1, blue: 1, alpha: 0.16),
            CGColor(red: 1, green: 1, blue: 1, alpha: 0.0)
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawRadialGradient(
        highlight,
        startCenter: CGPoint(x: cardRect.midX, y: cardRect.maxY),
        startRadius: 0,
        endCenter: CGPoint(x: cardRect.midX, y: cardRect.midY),
        endRadius: cardRect.width * 0.72,
        options: []
    )
    ctx.restoreGState()

    // Back tilted paper sheet (subtle depth)
    ctx.saveGState()
    ctx.translateBy(x: s * 0.5, y: s * 0.5)
    ctx.rotate(by: -0.09)
    let backSheet = CGRect(x: -s * 0.21, y: -s * 0.24, width: s * 0.42, height: s * 0.48)
    let backPath = CGPath(roundedRect: backSheet, cornerWidth: s * 0.055, cornerHeight: s * 0.055, transform: nil)
    ctx.setFillColor(CGColor(red: 0.96, green: 0.97, blue: 0.95, alpha: 0.28))
    ctx.addPath(backPath)
    ctx.fillPath()
    ctx.restoreGState()

    // Primary crisp ivory sheet ("一页" — OneLeaf)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.018), blur: s * 0.04, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.28))
    let sheetW = s * 0.46
    let sheetH = s * 0.54
    let sheetRect = CGRect(x: (s - sheetW) * 0.5, y: (s - sheetH) * 0.5, width: sheetW, height: sheetH)
    let sheetPath = CGPath(roundedRect: sheetRect, cornerWidth: s * 0.065, cornerHeight: s * 0.065, transform: nil)
    ctx.setFillColor(CGColor(red: 0.985, green: 0.982, blue: 0.968, alpha: 1.0))
    ctx.addPath(sheetPath)
    ctx.fillPath()
    ctx.restoreGState()

    // Minimalist leaf silhouette carved in emerald inside the sheet
    ctx.saveGState()
    let leafPath = CGMutablePath()
    let cx = s * 0.50
    let cy = s * 0.52
    let r = s * 0.145
    leafPath.move(to: CGPoint(x: cx - r * 0.72, y: cy - r * 0.65))
    leafPath.addQuadCurve(
        to: CGPoint(x: cx + r * 0.78, y: cy + r * 0.72),
        control: CGPoint(x: cx - r * 0.75, y: cy + r * 0.68)
    )
    leafPath.addQuadCurve(
        to: CGPoint(x: cx - r * 0.72, y: cy - r * 0.65),
        control: CGPoint(x: cx + r * 0.75, y: cy - r * 0.62)
    )
    leafPath.closeSubpath()

    ctx.setFillColor(CGColor(red: 0.15, green: 0.50, blue: 0.36, alpha: 0.92))
    ctx.addPath(leafPath)
    ctx.fillPath()

    // Delicate center vein line
    ctx.setStrokeColor(CGColor(red: 0.985, green: 0.982, blue: 0.968, alpha: 0.92))
    ctx.setLineWidth(max(1.2, s * 0.016))
    ctx.setLineCap(.round)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: cx - r * 0.65, y: cy - r * 0.58))
    ctx.addLine(to: CGPoint(x: cx + r * 0.38, y: cy + r * 0.36))
    ctx.strokePath()

    // Two calm subtle writing lines below the leaf
    ctx.setStrokeColor(CGColor(red: 0.15, green: 0.42, blue: 0.31, alpha: 0.28))
    ctx.setLineWidth(max(1.2, s * 0.018))
    let lineY1 = sheetRect.minY + sheetH * 0.22
    let lineY2 = sheetRect.minY + sheetH * 0.14
    ctx.beginPath()
    ctx.move(to: CGPoint(x: sheetRect.minX + sheetW * 0.20, y: lineY1))
    ctx.addLine(to: CGPoint(x: sheetRect.maxX - sheetW * 0.20, y: lineY1))
    ctx.move(to: CGPoint(x: sheetRect.minX + sheetW * 0.20, y: lineY2))
    ctx.addLine(to: CGPoint(x: sheetRect.maxX - sheetW * 0.38, y: lineY2))
    ctx.strokePath()
    ctx.restoreGState()

    // Crisp hairline border on squircle
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
    ctx.setLineWidth(max(1.0, s * 0.008))
    ctx.addPath(bgPath)
    ctx.strokePath()

    return ctx.makeImage()!
}

if isPNGMode {
    let outputPNG = URL(fileURLWithPath: CommandLine.arguments[2])
    let size = CommandLine.arguments.count >= 4 ? (Int(CommandLine.arguments[3]) ?? 512) : 512
    try FileManager.default.createDirectory(at: outputPNG.deletingLastPathComponent(), withIntermediateDirectories: true)
    let img = renderIcon(size: size)
    let dest = CGImageDestinationCreateWithURL(outputPNG as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, img, nil)
    CGImageDestinationFinalize(dest)
    print("Generated \(outputPNG.path) (\(size)x\(size))")
    exit(0)
}

let outputIcns = URL(fileURLWithPath: CommandLine.arguments[1])
let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("OneLeafIcon-\(UUID().uuidString)", isDirectory: true)
let iconsetDir = tempDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)
try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tempDir) }

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in specs {
    let img = renderIcon(size: px)
    let destURL = iconsetDir.appendingPathComponent(filename)
    let dest = CGImageDestinationCreateWithURL(destURL as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, img, nil)
    CGImageDestinationFinalize(dest)
}

try FileManager.default.createDirectory(at: outputIcns.deletingLastPathComponent(), withIntermediateDirectories: true)
let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetDir.path, "-o", outputIcns.path]
try proc.run()
proc.waitUntilExit()
if proc.terminationStatus != 0 {
    fputs("iconutil failed with status \(proc.terminationStatus)\n", stderr)
    exit(proc.terminationStatus)
}
print("Generated \(outputIcns.path)")
