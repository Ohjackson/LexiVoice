#!/usr/bin/env swift
// Draws the app icon and writes assets/AppIcon.icns and assets/icon.png (1024×1024).
// Usage: swift scripts/make_icon.swift   (run from the repo root)
import AppKit

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func roundedRect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
}

/// Drawn on a 1024pt canvas (macOS icon grid: 824pt body, 100pt margin for the shadow),
/// in the same frame as Quotepad's, Shotpad's and WallSlot's icons: a colored body with a cream card on it.
func drawIcon() {
    // Body: coral with the standard drop shadow.
    let body = roundedRect(100, 100, 824, 824, 185)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = color(0x000000, 0.28)
    shadow.shadowBlurRadius = 28
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.set()
    color(0xF26B5B).setFill()
    body.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: color(0xF7887A), ending: color(0xE0513F))!.draw(in: body, angle: -90)

    // Transcript card.
    NSGraphicsContext.saveGraphicsState()
    let cardShadow = NSShadow()
    cardShadow.shadowColor = color(0x7A2418, 0.30)
    cardShadow.shadowBlurRadius = 20
    cardShadow.shadowOffset = NSSize(width: 0, height: -8)
    cardShadow.set()
    color(0xFFFDF7).setFill()
    roundedRect(262, 236, 500, 560, 48).fill()
    NSGraphicsContext.restoreGraphicsState()

    // Text lines, with a gap in the second line for the highlighted word.
    color(0xD8CFBF).setFill()
    roundedRect(330, 676, 364, 34, 17).fill()
    roundedRect(330, 610, 120, 34, 17).fill()
    roundedRect(578, 610, 116, 34, 17).fill()
    roundedRect(330, 544, 300, 34, 17).fill()
    roundedRect(330, 478, 240, 34, 17).fill()

    // The word being read, highlighted — the app's signature feature.
    color(0xFF9C8F).setFill()
    roundedRect(462, 600, 104, 54, 14).fill()

    // Speaker badge.
    color(0x33312C).setFill()
    roundedRect(500, 286, 200, 150, 40).fill()
    color(0xFFFDF7).setFill()
    let speaker = NSBezierPath()
    speaker.move(to: NSPoint(x: 540, y: 340))
    for point in [(562.0, 340.0), (592.0, 316.0), (592.0, 406.0), (562.0, 382.0), (540.0, 382.0)] {
        speaker.line(to: NSPoint(x: point.0, y: point.1))
    }
    speaker.close()
    speaker.fill()
    color(0xFF9C8F).setStroke()
    for radius in [26.0, 48.0] {
        let arc = NSBezierPath()
        arc.lineWidth = 9
        arc.lineCapStyle = .round
        arc.appendArc(withCenter: NSPoint(x: 604, y: 361), radius: radius, startAngle: -45, endAngle: 45)
        arc.stroke()
    }
}

func png(size: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    rep.size = NSSize(width: size, height: size)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current!.imageInterpolation = .high
    let scale = CGFloat(size) / 1024
    NSGraphicsContext.current!.cgContext.scaleBy(x: scale, y: scale)
    drawIcon()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon-\(UUID().uuidString).iconset")
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try png(size: base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try png(size: base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}

try fm.createDirectory(atPath: "assets", withIntermediateDirectories: true)
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", "assets/AppIcon.icns"]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { fatalError("iconutil failed") }
try png(size: 1024).write(to: URL(fileURLWithPath: "assets/icon.png"))
try? fm.removeItem(at: iconset)
print("Wrote assets/AppIcon.icns and assets/icon.png")
