// Draws the LexiVoice app icon (1024×1024 PNG): a speech bubble holding a voice waveform
// on an indigo→teal squircle. Regenerate with: swift scripts/make_icon.swift assets/icon.png
import AppKit
import CoreGraphics

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let cs = CGColorSpace(name: CGColorSpace.displayP3)!
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: cs, components: [CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255, CGFloat(hex & 0xFF) / 255, a])!
}

// macOS icon grid: 824 pt body centred in the 1024 canvas, corner radius ~185.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let squircle = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)

// Drop shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 34, color: color(0x000000, 0.35))
ctx.addPath(squircle); ctx.setFillColor(color(0x2B2F9E)); ctx.fillPath()
ctx.restoreGState()

// Background gradient (top-left indigo → bottom-right teal)
ctx.saveGState()
ctx.addPath(squircle); ctx.clip()
let bg = CGGradient(colorsSpace: cs, colors: [color(0x4338CA), color(0x2563EB), color(0x0EA5A4)] as CFArray, locations: [0, 0.5, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 100, y: 924), end: CGPoint(x: 924, y: 100), options: [])
// Soft top light
let glow = CGGradient(colorsSpace: cs, colors: [color(0xFFFFFF, 0.22), color(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 360, y: 860), startRadius: 0, endCenter: CGPoint(x: 360, y: 860), endRadius: 620, options: [])
ctx.restoreGState()

// Speech bubble with a tail at bottom-left
let bubble = CGMutablePath()
let br = CGRect(x: 214, y: 330, width: 596, height: 420)
bubble.addPath(CGPath(roundedRect: br, cornerWidth: 150, cornerHeight: 150, transform: nil))
bubble.move(to: CGPoint(x: 300, y: 360))
bubble.addCurve(to: CGPoint(x: 236, y: 232), control1: CGPoint(x: 296, y: 300), control2: CGPoint(x: 272, y: 256))
bubble.addCurve(to: CGPoint(x: 420, y: 345), control1: CGPoint(x: 320, y: 240), control2: CGPoint(x: 380, y: 290))
bubble.closeSubpath()
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0x0B1460, 0.35))
ctx.addPath(bubble); ctx.setFillColor(color(0xFFFFFF)); ctx.fillPath()
ctx.restoreGState()

// Waveform bars inside the bubble, filled with the background gradient
let heights: [CGFloat] = [86, 170, 250, 300, 230, 150, 210, 120]
let barW: CGFloat = 38, gap: CGFloat = 22
let totalW = CGFloat(heights.count) * barW + CGFloat(heights.count - 1) * gap
var x = br.midX - totalW / 2
let bars = CGMutablePath()
for h in heights {
    bars.addPath(CGPath(roundedRect: CGRect(x: x, y: br.midY - h / 2, width: barW, height: h), cornerWidth: barW / 2, cornerHeight: barW / 2, transform: nil))
    x += barW + gap
}
ctx.saveGState()
ctx.addPath(bars); ctx.clip()
let fg = CGGradient(colorsSpace: cs, colors: [color(0x4F46E5), color(0x0EA5A4)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(fg, start: CGPoint(x: br.minX, y: br.maxY), end: CGPoint(x: br.maxX, y: br.minY), options: [])
ctx.restoreGState()

let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
