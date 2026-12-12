#!/usr/bin/env swift
import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate-icon.swift <output-icns-path>\n", stderr)
    exit(1)
}

let outputICNS = CommandLine.arguments[1]
let tempDir = URL(fileURLWithPath: "/tmp/ws-iconset-\(UUID().uuidString)")
let iconsetDir = tempDir.appendingPathComponent("AppIcon.iconset")
try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tempDir) }

func renderIcon(pointSize: Int, scale: Int) -> Data {
    let pixelSize = pointSize * scale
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
    rep.size = NSSize(width: pointSize, height: pointSize)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))

    let s = CGFloat(pointSize)
    let margin = s * 0.08
    let rect = CGRect(x: margin, y: margin, width: s - margin * 2, height: s - margin * 2)
    let cornerRadius = rect.width * 0.225

    // Background rounded square with subtle shadow + vibrant blue-indigo gradient
    let bgPath = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let colors = [
        CGColor(red: 0.11, green: 0.45, blue: 0.96, alpha: 1.0),
        CGColor(red: 0.25, green: 0.20, blue: 0.82, alpha: 1.0)
    ] as CFArray
    let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: rect.minX, y: rect.maxY),
        end: CGPoint(x: rect.maxX, y: rect.minY),
        options: []
    )

    // Subtle top highlight
    let highlightColors = [
        CGColor(red: 1, green: 1, blue: 1, alpha: 0.22),
        CGColor(red: 1, green: 1, blue: 1, alpha: 0.0)
    ] as CFArray
    let highlightGrad = CGGradient(colorsSpace: colorSpace, colors: highlightColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        highlightGrad,
        start: CGPoint(x: rect.midX, y: rect.maxY),
        end: CGPoint(x: rect.midX, y: rect.midY),
        options: []
    )
    ctx.restoreGState()

    // Subtle border stroke
    ctx.addPath(bgPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.25))
    ctx.setLineWidth(max(1.0, s * 0.012))
    ctx.strokePath()

    // Draw stylized folder/workspace card in back-left
    let cardW = s * 0.46
    let cardH = s * 0.34
    let cardRect = CGRect(x: s * 0.20, y: s * 0.36, width: cardW, height: cardH)
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: s * 0.06, cornerHeight: s * 0.06, transform: nil)
    ctx.addPath(cardPath)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
    ctx.fillPath()
    ctx.addPath(cardPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.7))
    ctx.setLineWidth(max(1.0, s * 0.024))
    ctx.strokePath()

    // Code lines inside workspace card
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.85))
    ctx.setLineCap(.round)
    ctx.setLineWidth(max(1.0, s * 0.028))
    let lineX = cardRect.minX + s * 0.065
    let y1 = cardRect.maxY - s * 0.11
    let y2 = cardRect.maxY - s * 0.19
    let y3 = cardRect.maxY - s * 0.27
    ctx.move(to: CGPoint(x: lineX, y: y1))
    ctx.addLine(to: CGPoint(x: lineX + s * 0.22, y: y1))
    ctx.move(to: CGPoint(x: lineX, y: y2))
    ctx.addLine(to: CGPoint(x: lineX + s * 0.16, y: y2))
    ctx.move(to: CGPoint(x: lineX, y: y3))
    ctx.addLine(to: CGPoint(x: lineX + s * 0.11, y: y3))
    ctx.strokePath()

    // Draw crisp white magnifying glass in front-right
    let lensCenter = CGPoint(x: s * 0.59, y: s * 0.46)
    let lensRadius = s * 0.16
    let strokeW = max(1.5, s * 0.055)

    // Translucent lens fill
    ctx.setFillColor(CGColor(red: 0.14, green: 0.28, blue: 0.78, alpha: 0.85))
    ctx.fillEllipse(in: CGRect(
        x: lensCenter.x - lensRadius,
        y: lensCenter.y - lensRadius,
        width: lensRadius * 2,
        height: lensRadius * 2
    ))

    // Handle
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.98))
    ctx.setLineWidth(strokeW * 1.15)
    ctx.setLineCap(.round)
    let angle = -CGFloat.pi / 4.0
    let handleStart = CGPoint(
        x: lensCenter.x + cos(angle) * (lensRadius + strokeW * 0.35),
        y: lensCenter.y + sin(angle) * (lensRadius + strokeW * 0.35)
    )
    let handleEnd = CGPoint(
        x: lensCenter.x + cos(angle) * (lensRadius + s * 0.16),
        y: lensCenter.y + sin(angle) * (lensRadius + s * 0.16)
    )
    ctx.move(to: handleStart)
    ctx.addLine(to: handleEnd)
    ctx.strokePath()

    // Lens ring
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.98))
    ctx.setLineWidth(strokeW)
    ctx.strokeEllipse(in: CGRect(
        x: lensCenter.x - lensRadius,
        y: lensCenter.y - lensRadius,
        width: lensRadius * 2,
        height: lensRadius * 2
    ))

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

// Standard Apple ICNS PNG chunks (16, 32, 64, 128, 256, 512, 1024 px)
let chunks: [(String, Int)] = [
    ("icp4", 16),
    ("icp5", 32),
    ("icp6", 64),
    ("ic07", 128),
    ("ic08", 256),
    ("ic09", 512),
    ("ic10", 1024)
]

var body = Data()
for (ostype, px) in chunks {
    let png = renderIcon(pointSize: px, scale: 1)
    body.append(contentsOf: ostype.utf8)
    var chunkLength = UInt32(8 + png.count).bigEndian
    body.append(Data(bytes: &chunkLength, count: 4))
    body.append(png)
}

var icns = Data("icns".utf8)
var totalLength = UInt32(8 + body.count).bigEndian
icns.append(Data(bytes: &totalLength, count: 4))
icns.append(body)

try icns.write(to: URL(fileURLWithPath: outputICNS))
print("Generated icon: \(outputICNS) (\(icns.count) bytes)")
