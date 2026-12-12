#!/usr/bin/env swift
import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate-icon.swift <resources-dir>\n", stderr)
    exit(1)
}

let resourcesDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let iconsDir = resourcesDir.appendingPathComponent("Icons", isDirectory: true)
try FileManager.default.createDirectory(at: iconsDir, withIntermediateDirectories: true)

func makeCanvas(pixelSize: Int, draw: (CGContext, CGFloat) -> Void) -> Data {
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
    rep.size = NSSize(width: pixelSize, height: pixelSize)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    draw(ctx, CGFloat(pixelSize))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

func drawSquircleBackground(
    _ ctx: CGContext,
    size s: CGFloat,
    topColor: CGColor,
    bottomColor: CGColor,
    borderAlpha: CGFloat = 0.22
) {
    let margin = s * 0.06
    let rect = CGRect(x: margin, y: margin, width: s - margin * 2, height: s - margin * 2)
    let radius = rect.width * 0.225
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()

    let cs = CGColorSpaceCreateDeviceRGB()
    let grad = CGGradient(colorsSpace: cs, colors: [topColor, bottomColor] as CFArray, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        grad,
        start: CGPoint(x: rect.minX, y: rect.maxY),
        end: CGPoint(x: rect.maxX, y: rect.minY),
        options: []
    )

    let gloss = CGGradient(
        colorsSpace: cs,
        colors: [CGColor(red: 1, green: 1, blue: 1, alpha: 0.18), CGColor(red: 1, green: 1, blue: 1, alpha: 0.0)] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawLinearGradient(
        gloss,
        start: CGPoint(x: rect.midX, y: rect.maxY),
        end: CGPoint(x: rect.midX, y: rect.midY),
        options: []
    )
    ctx.restoreGState()

    ctx.addPath(path)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: borderAlpha))
    ctx.setLineWidth(max(1.0, s * 0.014))
    ctx.strokePath()
}

func drawCenteredText(
    _ text: String,
    in size: CGFloat,
    fontSizeRatio: CGFloat,
    weight: NSFont.Weight = .bold,
    design: NSFontDescriptor.SystemDesign = .rounded,
    color: NSColor = .white,
    yOffsetRatio: CGFloat = 0.0
) {
    let baseFont = NSFont.systemFont(ofSize: size * fontSizeRatio, weight: weight)
    let font: NSFont
    if let descriptor = baseFont.fontDescriptor.withDesign(design),
       let designed = NSFont(descriptor: descriptor, size: size * fontSizeRatio) {
        font = designed
    } else {
        font = baseFont
    }
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color
    ]
    let str = NSAttributedString(string: text, attributes: attrs)
    let textSize = str.size()
    let origin = NSPoint(
        x: (size - textSize.width) / 2.0,
        y: (size - textSize.height) / 2.0 + size * yOffsetRatio
    )
    str.draw(at: origin)
}

// MARK: - 1. OmniHistory Main App Icon

func drawOmniHistoryIcon(_ ctx: CGContext, size s: CGFloat) {
    drawSquircleBackground(
        ctx,
        size: s,
        topColor: CGColor(red: 0.14, green: 0.48, blue: 0.98, alpha: 1.0),
        bottomColor: CGColor(red: 0.34, green: 0.18, blue: 0.86, alpha: 1.0)
    )

    // Back stacked history card
    let backCard = CGRect(x: s * 0.24, y: s * 0.44, width: s * 0.46, height: s * 0.31)
    let backPath = CGPath(roundedRect: backCard, cornerWidth: s * 0.055, cornerHeight: s * 0.055, transform: nil)
    ctx.addPath(backPath)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
    ctx.fillPath()

    // Front history card
    let frontCard = CGRect(x: s * 0.18, y: s * 0.34, width: s * 0.48, height: s * 0.34)
    let frontPath = CGPath(roundedRect: frontCard, cornerWidth: s * 0.06, cornerHeight: s * 0.06, transform: nil)
    ctx.addPath(frontPath)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.24))
    ctx.fillPath()
    ctx.addPath(frontPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.78))
    ctx.setLineWidth(max(1.0, s * 0.022))
    ctx.strokePath()

    // Lines inside card
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.90))
    ctx.setLineCap(.round)
    ctx.setLineWidth(max(1.0, s * 0.028))
    let lx = frontCard.minX + s * 0.065
    for (idx, widthRatio) in [0.24, 0.18, 0.12].enumerated() {
        let ly = frontCard.maxY - s * (0.105 + CGFloat(idx) * 0.08)
        ctx.move(to: CGPoint(x: lx, y: ly))
        ctx.addLine(to: CGPoint(x: lx + s * widthRatio, y: ly))
    }
    ctx.strokePath()

    // Crisp Spotlight magnifying glass
    let center = CGPoint(x: s * 0.60, y: s * 0.44)
    let radius = s * 0.165
    let strokeW = max(1.5, s * 0.052)

    ctx.setFillColor(CGColor(red: 0.18, green: 0.25, blue: 0.80, alpha: 0.88))
    ctx.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))

    let angle = -CGFloat.pi / 4.0
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.98))
    ctx.setLineWidth(strokeW * 1.15)
    ctx.setLineCap(.round)
    ctx.move(to: CGPoint(
        x: center.x + cos(angle) * (radius + strokeW * 0.3),
        y: center.y + sin(angle) * (radius + strokeW * 0.3)
    ))
    ctx.addLine(to: CGPoint(
        x: center.x + cos(angle) * (radius + s * 0.165),
        y: center.y + sin(angle) * (radius + s * 0.165)
    ))
    ctx.strokePath()

    ctx.setLineWidth(strokeW)
    ctx.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))

    // Subtle sparkle inside lens representing omni/AI search
    let spR = s * 0.065
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.95))
    ctx.move(to: CGPoint(x: center.x, y: center.y + spR))
    ctx.addQuadCurve(to: CGPoint(x: center.x + spR, y: center.y), control: center)
    ctx.addQuadCurve(to: CGPoint(x: center.x, y: center.y - spR), control: center)
    ctx.addQuadCurve(to: CGPoint(x: center.x - spR, y: center.y), control: center)
    ctx.addQuadCurve(to: CGPoint(x: center.x, y: center.y + spR), control: center)
    ctx.fillPath()
}

// MARK: - 2. Bundled Agent & SSH Brand Icons (128x128)

func drawClaudeIcon(_ ctx: CGContext, size s: CGFloat) {
    // Anthropic terracotta starburst
    drawSquircleBackground(
        ctx,
        size: s,
        topColor: CGColor(red: 0.89, green: 0.51, blue: 0.37, alpha: 1.0),
        bottomColor: CGColor(red: 0.78, green: 0.38, blue: 0.25, alpha: 1.0)
    )
    let center = CGPoint(x: s * 0.5, y: s * 0.5)
    let rayCount = 12
    ctx.setStrokeColor(CGColor(red: 1, green: 0.98, blue: 0.95, alpha: 0.98))
    ctx.setLineCap(.round)
    for i in 0..<rayCount {
        let angle = CGFloat(i) * (2 * .pi / CGFloat(rayCount)) + 0.15
        let outerR = (i % 2 == 0) ? s * 0.30 : s * 0.24
        let innerR = s * 0.075
        ctx.setLineWidth(s * (i % 2 == 0 ? 0.055 : 0.042))
        ctx.move(to: CGPoint(x: center.x + cos(angle) * innerR, y: center.y + sin(angle) * innerR))
        ctx.addLine(to: CGPoint(x: center.x + cos(angle) * outerR, y: center.y + sin(angle) * outerR))
        ctx.strokePath()
    }
    ctx.setFillColor(CGColor(red: 1, green: 0.98, blue: 0.95, alpha: 0.98))
    ctx.fillEllipse(in: CGRect(x: center.x - s * 0.08, y: center.y - s * 0.08, width: s * 0.16, height: s * 0.16))
}

func drawCodexIcon(_ ctx: CGContext, size s: CGFloat) {
    // OpenAI / Codex dark charcoal with 6-petal geometric knot
    drawSquircleBackground(
        ctx,
        size: s,
        topColor: CGColor(red: 0.14, green: 0.15, blue: 0.18, alpha: 1.0),
        bottomColor: CGColor(red: 0.07, green: 0.08, blue: 0.10, alpha: 1.0)
    )
    let center = CGPoint(x: s * 0.5, y: s * 0.5)
    ctx.setStrokeColor(CGColor(red: 0.96, green: 0.98, blue: 1.0, alpha: 0.96))
    ctx.setLineWidth(s * 0.048)
    let orbit = s * 0.125
    let petalR = s * 0.155
    for i in 0..<6 {
        let angle = CGFloat(i) * (.pi / 3.0) + .pi / 6.0
        let cx = center.x + cos(angle) * orbit
        let cy = center.y + sin(angle) * orbit
        let rect = CGRect(x: cx - petalR, y: cy - petalR, width: petalR * 2, height: petalR * 2)
        let path = CGPath(roundedRect: rect, cornerWidth: petalR * 0.85, cornerHeight: petalR * 0.85, transform: nil)
        ctx.addPath(path)
        ctx.strokePath()
    }
    ctx.setFillColor(CGColor(red: 0.10, green: 0.11, blue: 0.13, alpha: 1.0))
    ctx.fillEllipse(in: CGRect(x: center.x - s * 0.075, y: center.y - s * 0.075, width: s * 0.15, height: s * 0.15))
}

func drawOpenCodeIcon(_ ctx: CGContext, size s: CGFloat) {
    // OpenCode iconic minimal obsidian nested frame O mark
    drawSquircleBackground(
        ctx,
        size: s,
        topColor: CGColor(red: 0.15, green: 0.15, blue: 0.17, alpha: 1.0),
        bottomColor: CGColor(red: 0.08, green: 0.08, blue: 0.10, alpha: 1.0)
    )
    let outer = CGRect(x: s * 0.24, y: s * 0.20, width: s * 0.52, height: s * 0.60)
    ctx.setStrokeColor(CGColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1.0))
    ctx.setLineWidth(s * 0.085)
    ctx.stroke(outer)

    let inner = CGRect(x: s * 0.37, y: s * 0.35, width: s * 0.26, height: s * 0.30)
    ctx.setFillColor(CGColor(red: 0.52, green: 0.53, blue: 0.58, alpha: 0.95))
    ctx.fill(inner)
}

func drawAntigravityIcon(_ ctx: CGContext, size s: CGFloat) {
    // Antigravity: vibrant Google-blue/cyan gradient + floating A-delta wing + 4-point sparkle
    drawSquircleBackground(
        ctx,
        size: s,
        topColor: CGColor(red: 0.15, green: 0.52, blue: 0.99, alpha: 1.0),
        bottomColor: CGColor(red: 0.24, green: 0.24, blue: 0.88, alpha: 1.0)
    )
    // Floating stylized delta/A arc
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.98))
    ctx.setLineWidth(s * 0.085)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.move(to: CGPoint(x: s * 0.26, y: s * 0.27))
    ctx.addQuadCurve(to: CGPoint(x: s * 0.50, y: s * 0.74), control: CGPoint(x: s * 0.40, y: s * 0.66))
    ctx.addQuadCurve(to: CGPoint(x: s * 0.74, y: s * 0.27), control: CGPoint(x: s * 0.60, y: s * 0.66))
    ctx.strokePath()

    // Four-point star sparkle hovering at center-bottom
    let c = CGPoint(x: s * 0.50, y: s * 0.36)
    let r = s * 0.115
    ctx.setFillColor(CGColor(red: 0.72, green: 0.93, blue: 1.0, alpha: 1.0))
    ctx.move(to: CGPoint(x: c.x, y: c.y + r))
    ctx.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: c)
    ctx.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: c)
    ctx.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: c)
    ctx.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: c)
    ctx.fillPath()
}

func drawDshIcon(_ ctx: CGContext, size s: CGFloat) {
    // DeepSeek Harness: DeepSeek royal blue + stylized whale/wave silhouette
    drawSquircleBackground(
        ctx,
        size: s,
        topColor: CGColor(red: 0.31, green: 0.44, blue: 1.0, alpha: 1.0),
        bottomColor: CGColor(red: 0.18, green: 0.27, blue: 0.85, alpha: 1.0)
    )
    // Stylized whale body + tail
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.96))
    let body = CGMutablePath()
    body.move(to: CGPoint(x: s * 0.22, y: s * 0.42))
    body.addCurve(
        to: CGPoint(x: s * 0.76, y: s * 0.48),
        control1: CGPoint(x: s * 0.24, y: s * 0.72),
        control2: CGPoint(x: s * 0.66, y: s * 0.74)
    )
    body.addQuadCurve(to: CGPoint(x: s * 0.83, y: s * 0.64), control: CGPoint(x: s * 0.80, y: s * 0.54))
    body.addQuadCurve(to: CGPoint(x: s * 0.74, y: s * 0.56), control: CGPoint(x: s * 0.77, y: s * 0.62))
    body.addQuadCurve(to: CGPoint(x: s * 0.68, y: s * 0.33), control: CGPoint(x: s * 0.78, y: s * 0.40))
    body.addCurve(
        to: CGPoint(x: s * 0.22, y: s * 0.42),
        control1: CGPoint(x: s * 0.52, y: s * 0.26),
        control2: CGPoint(x: s * 0.24, y: s * 0.28)
    )
    ctx.addPath(body)
    ctx.fillPath()

    // Eye
    ctx.setFillColor(CGColor(red: 0.22, green: 0.32, blue: 0.90, alpha: 1.0))
    ctx.fillEllipse(in: CGRect(x: s * 0.33, y: s * 0.47, width: s * 0.065, height: s * 0.065))
}

func drawPiIcon(_ ctx: CGContext, size s: CGFloat) {
    // Pi coding agent: violet-indigo gradient + bold crisp π
    drawSquircleBackground(
        ctx,
        size: s,
        topColor: CGColor(red: 0.54, green: 0.27, blue: 0.96, alpha: 1.0),
        bottomColor: CGColor(red: 0.32, green: 0.20, blue: 0.82, alpha: 1.0)
    )
    drawCenteredText("π", in: s, fontSizeRatio: 0.64, weight: .bold, design: .serif, yOffsetRatio: 0.03)
}

func drawOmpIcon(_ ctx: CGContext, size s: CGFloat) {
    // Oh-My-Pi: rich emerald-teal gradient + crisp Ω/π mark
    drawSquircleBackground(
        ctx,
        size: s,
        topColor: CGColor(red: 0.06, green: 0.68, blue: 0.55, alpha: 1.0),
        bottomColor: CGColor(red: 0.04, green: 0.44, blue: 0.46, alpha: 1.0)
    )
    drawCenteredText("Ω", in: s, fontSizeRatio: 0.56, weight: .bold, design: .rounded, yOffsetRatio: 0.02)
}

func drawKimiIcon(_ ctx: CGContext, size s: CGFloat) {
    // Kimi Code fallback icon (real Kimi Code.app icon is used when app is installed)
    drawSquircleBackground(
        ctx,
        size: s,
        topColor: CGColor(red: 0.12, green: 0.15, blue: 0.22, alpha: 1.0),
        bottomColor: CGColor(red: 0.05, green: 0.07, blue: 0.12, alpha: 1.0)
    )
    drawCenteredText("K", in: s, fontSizeRatio: 0.56, weight: .heavy, design: .rounded)
    // Bright accent dot
    ctx.setFillColor(CGColor(red: 0.22, green: 0.82, blue: 1.0, alpha: 1.0))
    ctx.fillEllipse(in: CGRect(x: s * 0.66, y: s * 0.64, width: s * 0.11, height: s * 0.11))
}

func drawSSHIcon(_ ctx: CGContext, size s: CGFloat) {
    // SSH Host: crisp slate terminal card + cyan/emerald >_ prompt + small globe/network ring
    drawSquircleBackground(
        ctx,
        size: s,
        topColor: CGColor(red: 0.17, green: 0.24, blue: 0.34, alpha: 1.0),
        bottomColor: CGColor(red: 0.09, green: 0.13, blue: 0.20, alpha: 1.0)
    )
    // Chevron >
    ctx.setStrokeColor(CGColor(red: 0.30, green: 0.90, blue: 0.65, alpha: 1.0))
    ctx.setLineWidth(s * 0.075)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.move(to: CGPoint(x: s * 0.25, y: s * 0.62))
    ctx.addLine(to: CGPoint(x: s * 0.44, y: s * 0.48))
    ctx.addLine(to: CGPoint(x: s * 0.25, y: s * 0.34))
    ctx.strokePath()

    // Underscore _
    ctx.setStrokeColor(CGColor(red: 0.92, green: 0.96, blue: 1.0, alpha: 0.96))
    ctx.move(to: CGPoint(x: s * 0.52, y: s * 0.34))
    ctx.addLine(to: CGPoint(x: s * 0.75, y: s * 0.34))
    ctx.strokePath()

    // Small network indicator dot in top-right
    ctx.setFillColor(CGColor(red: 0.30, green: 0.90, blue: 0.65, alpha: 0.95))
    ctx.fillEllipse(in: CGRect(x: s * 0.68, y: s * 0.66, width: s * 0.11, height: s * 0.11))
}

// Generate AppIcon.icns (standard Apple ICNS PNG chunks)
let chunks: [(String, Int)] = [
    ("icp4", 16), ("icp5", 32), ("icp6", 64),
    ("ic07", 128), ("ic08", 256), ("ic09", 512), ("ic10", 1024)
]
var body = Data()
for (ostype, px) in chunks {
    let png = makeCanvas(pixelSize: px, draw: drawOmniHistoryIcon)
    body.append(contentsOf: ostype.utf8)
    var chunkLength = UInt32(8 + png.count).bigEndian
    body.append(Data(bytes: &chunkLength, count: 4))
    body.append(png)
}
var icns = Data("icns".utf8)
var totalLength = UInt32(8 + body.count).bigEndian
icns.append(Data(bytes: &totalLength, count: 4))
icns.append(body)
let icnsURL = resourcesDir.appendingPathComponent("AppIcon.icns")
try icns.write(to: icnsURL)
print("Generated \(icnsURL.path) (\(icns.count) bytes)")

// Generate 128x128 PNG icons for all CLI agents & SSH
let iconBuilders: [(String, (CGContext, CGFloat) -> Void)] = [
    ("claude", drawClaudeIcon),
    ("codex", drawCodexIcon),
    ("opencode", drawOpenCodeIcon),
    ("antigravity", drawAntigravityIcon),
    ("dsh", drawDshIcon),
    ("pi", drawPiIcon),
    ("omp", drawOmpIcon),
    ("kimi-code", drawKimiIcon),
    ("ssh", drawSSHIcon)
]

for (name, builder) in iconBuilders {
    let png = makeCanvas(pixelSize: 128, draw: builder)
    let fileURL = iconsDir.appendingPathComponent("\(name).png")
    try png.write(to: fileURL)
    print("Generated \(fileURL.path) (\(png.count) bytes)")
}
