#!/usr/bin/env swift
// Renders the app icon at all macOS sizes and packs it into Resources/AppIcon.icns.
// Usage: swift scripts/make-icon.swift
import AppKit

func render(size: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let s = size / 1024
    ctx.scaleBy(x: s, y: s)

    // macOS icon grid: 824pt body inside a 1024 canvas.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

    // Drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    ctx.addPath(shape); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath()
    ctx.restoreGState()

    // Background gradient
    ctx.saveGState()
    ctx.addPath(shape); ctx.clip()
    let space = CGColorSpaceCreateDeviceRGB()
    let bg = CGGradient(colorsSpace: space, colors: [
        NSColor(srgbRed: 0.10, green: 0.20, blue: 0.38, alpha: 1).cgColor,
        NSColor(srgbRed: 0.03, green: 0.07, blue: 0.15, alpha: 1).cgColor,
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])

    let center = CGPoint(x: 512, y: 500)
    let amber = NSColor(srgbRed: 1.0, green: 0.78, blue: 0.20, alpha: 1)

    // Radar sweep wedge
    ctx.saveGState()
    let wedge = CGMutablePath()
    wedge.move(to: center)
    wedge.addArc(center: center, radius: 380, startAngle: .pi * 0.18, endAngle: .pi * 0.52, clockwise: false)
    wedge.closeSubpath()
    ctx.addPath(wedge); ctx.clip()
    let sweep = CGGradient(colorsSpace: space, colors: [
        amber.withAlphaComponent(0.55).cgColor, amber.withAlphaComponent(0.0).cgColor,
    ] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(sweep, startCenter: center, startRadius: 0, endCenter: center, endRadius: 380, options: [])
    ctx.restoreGState()

    // Range rings
    for (i, r) in [150.0, 255.0, 360.0].enumerated() {
        ctx.setStrokeColor(amber.withAlphaComponent(0.75 - Double(i) * 0.2).cgColor)
        ctx.setLineWidth(14)
        ctx.addArc(center: center, radius: r, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.strokePath()
    }

    // Discovered "devices" on the rings
    for (angle, r, dot) in [(0.30, 255.0, 26.0), (0.44, 360.0, 22.0), (1.15, 360.0, 18.0), (1.72, 255.0, 18.0)] {
        let p = CGPoint(x: center.x + cos(.pi * angle) * r, y: center.y + sin(.pi * angle) * r)
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 24, color: amber.cgColor)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillEllipse(in: CGRect(x: p.x - dot, y: p.y - dot, width: dot * 2, height: dot * 2))
        ctx.restoreGState()
    }

    // Camera lens in the centre
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 20, color: NSColor.black.withAlphaComponent(0.5).cgColor)
    ctx.setFillColor(NSColor(white: 0.96, alpha: 1).cgColor)
    ctx.fillEllipse(in: CGRect(x: center.x - 100, y: center.y - 100, width: 200, height: 200))
    ctx.restoreGState()
    let lens = CGGradient(colorsSpace: space, colors: [
        NSColor(srgbRed: 0.25, green: 0.45, blue: 0.75, alpha: 1).cgColor,
        NSColor(srgbRed: 0.02, green: 0.04, blue: 0.10, alpha: 1).cgColor,
    ] as CFArray, locations: [0, 1])!
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: center.x - 66, y: center.y - 66, width: 132, height: 132)); ctx.clip()
    ctx.drawRadialGradient(lens, startCenter: CGPoint(x: center.x - 18, y: center.y + 18), startRadius: 0,
                           endCenter: center, endRadius: 66, options: [])
    ctx.restoreGState()
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.85).cgColor)
    ctx.fillEllipse(in: CGRect(x: center.x - 38, y: center.y + 14, width: 26, height: 26))

    // Subtle top highlight
    let gloss = CGGradient(colorsSpace: space, colors: [
        NSColor.white.withAlphaComponent(0.10).cgColor, NSColor.white.withAlphaComponent(0).cgColor,
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gloss, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 600), options: [])
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = CGFloat(base * scale)
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try render(size: px).representation(using: .png, properties: [:])!.write(to: iconset.appendingPathComponent(name))
    }
}
try render(size: 1024).representation(using: .png, properties: [:])!
    .write(to: root.appendingPathComponent("Resources/AppIcon.png"))

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", root.appendingPathComponent("Resources/AppIcon.icns").path]
try iconutil.run()
iconutil.waitUntilExit()
print(iconutil.terminationStatus == 0 ? "Wrote Resources/AppIcon.icns" : "iconutil failed")
