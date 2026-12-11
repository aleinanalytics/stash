// Draws the Stash app icon and writes Resources/AppIcon.icns.
// Run from the repository root:  swift tools/make-icon.swift
import AppKit

func color(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

func shadow(_ y: CGFloat, _ blur: CGFloat, _ alpha: CGFloat) {
    let s = NSShadow()
    s.shadowOffset = NSSize(width: 0, height: y)
    s.shadowBlurRadius = blur
    s.shadowColor = NSColor.black.withAlphaComponent(alpha)
    s.set()
}

/// A file card with a folded corner and a few text lines, centred on (0,0).
func card(fill: NSColor, lines: NSColor) {
    let w: CGFloat = 300, h: CGFloat = 370, fold: CGFloat = 70
    let r = NSRect(x: -w / 2, y: -h / 2, width: w, height: h)
    let p = NSBezierPath()
    p.move(to: NSPoint(x: r.minX + 34, y: r.minY))
    p.line(to: NSPoint(x: r.maxX - 34, y: r.minY))
    p.curve(to: NSPoint(x: r.maxX, y: r.minY + 34), controlPoint1: NSPoint(x: r.maxX - 10, y: r.minY), controlPoint2: NSPoint(x: r.maxX, y: r.minY + 10))
    p.line(to: NSPoint(x: r.maxX, y: r.maxY - fold))
    p.line(to: NSPoint(x: r.maxX - fold, y: r.maxY))
    p.line(to: NSPoint(x: r.minX + 34, y: r.maxY))
    p.curve(to: NSPoint(x: r.minX, y: r.maxY - 34), controlPoint1: NSPoint(x: r.minX + 10, y: r.maxY), controlPoint2: NSPoint(x: r.minX, y: r.maxY - 10))
    p.line(to: NSPoint(x: r.minX, y: r.minY + 34))
    p.curve(to: NSPoint(x: r.minX + 34, y: r.minY), controlPoint1: NSPoint(x: r.minX, y: r.minY + 10), controlPoint2: NSPoint(x: r.minX + 10, y: r.minY))
    p.close()
    NSGraphicsContext.saveGraphicsState()
    shadow(-10, 26, 0.22)
    fill.setFill()
    p.fill()
    NSGraphicsContext.restoreGraphicsState()

    let corner = NSBezierPath()
    corner.move(to: NSPoint(x: r.maxX - fold, y: r.maxY))
    corner.line(to: NSPoint(x: r.maxX - fold, y: r.maxY - fold + 14))
    corner.curve(to: NSPoint(x: r.maxX - fold + 14, y: r.maxY - fold), controlPoint1: NSPoint(x: r.maxX - fold, y: r.maxY - fold + 4), controlPoint2: NSPoint(x: r.maxX - fold + 4, y: r.maxY - fold))
    corner.line(to: NSPoint(x: r.maxX, y: r.maxY - fold))
    corner.close()
    lines.withAlphaComponent(0.5).setFill()
    corner.fill()

    lines.setFill()
    for (i, len) in [0.62, 0.74, 0.5].enumerated() {
        let y = r.maxY - 130 - CGFloat(i) * 46
        NSBezierPath(roundedRect: NSRect(x: r.minX + 46, y: y, width: (w - 92) * len, height: 20), xRadius: 10, yRadius: 10).fill()
    }
}

func drawIcon() {
    // Background: the standard macOS icon grid (824 pt tile on a 1024 canvas).
    let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
    let bg = NSBezierPath(roundedRect: tile, xRadius: 186, yRadius: 186)
    NSGraphicsContext.saveGraphicsState()
    shadow(-12, 30, 0.32)
    color(0xF25C54).setFill()
    bg.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [color(0xFFB347), color(0xF7845E), color(0xEE5566)])!.draw(in: bg, angle: -90)

    // Cards resting in the tray.
    let ctx = NSGraphicsContext.current!.cgContext
    for (dx, dy, angle, fill, lines) in [(-70.0, 560.0, 11.0, color(0xFFE9D6), color(0xF7B48C)),
                                         (78.0, 572.0, -9.0, color(0xFFF4EA), color(0xF59E80)),
                                         (0.0, 590.0, 0.0, NSColor.white, color(0xF28A78))] {
        ctx.saveGState()
        ctx.translateBy(x: 512 + dx, y: dy)
        ctx.rotate(by: angle * .pi / 180)
        card(fill: fill, lines: lines)
        ctx.restoreGState()
    }

    // Tray front.
    let tray = NSBezierPath()
    let top: CGFloat = 430, bottom: CGFloat = 236, left: CGFloat = 214, right: CGFloat = 810
    tray.move(to: NSPoint(x: left, y: top))
    tray.line(to: NSPoint(x: right, y: top))
    tray.line(to: NSPoint(x: right - 34, y: bottom + 52))
    tray.curve(to: NSPoint(x: right - 100, y: bottom), controlPoint1: NSPoint(x: right - 42, y: bottom + 18), controlPoint2: NSPoint(x: right - 66, y: bottom))
    tray.line(to: NSPoint(x: left + 100, y: bottom))
    tray.curve(to: NSPoint(x: left + 34, y: bottom + 52), controlPoint1: NSPoint(x: left + 66, y: bottom), controlPoint2: NSPoint(x: left + 42, y: bottom + 18))
    tray.close()
    NSGraphicsContext.saveGraphicsState()
    shadow(-8, 22, 0.25)
    NSColor.white.setFill()
    tray.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [NSColor.white, color(0xFDEDE6)])!.draw(in: tray, angle: -90)

    // Rim and a slot on the tray front.
    color(0xFFFFFF).setFill()
    NSBezierPath(roundedRect: NSRect(x: left - 16, y: top - 12, width: right - left + 32, height: 34), xRadius: 17, yRadius: 17).fill()
    color(0xF4A089).setFill()
    NSBezierPath(roundedRect: NSRect(x: 430, y: 318, width: 164, height: 26), xRadius: 13, yRadius: 13).fill()
}

func png(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: 1024, height: 1024)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current!.imageInterpolation = .high
    drawIcon()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? fm.removeItem(at: iconset)
try! fm.createDirectory(at: iconset, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try! png(size).write(to: iconset.appendingPathComponent("icon_\(size)x\(size).png"))
    try! png(size * 2).write(to: iconset.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
try! png(1024).write(to: URL(fileURLWithPath: "Resources/AppIcon-1024.png"))
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"]
try! p.run()
p.waitUntilExit()
print(p.terminationStatus == 0 ? "Wrote Resources/AppIcon.icns" : "iconutil failed")
