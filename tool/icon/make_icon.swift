// Generates the 1024×1024 ClipLift app icon (opaque, no alpha) with CoreGraphics.
// Usage: swift tool/icon/make_icon.swift <out.png>
import AppKit
import CoreGraphics

let size = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}
let S = CGFloat(size)

// Background: near-black diagonal gradient.
let bg = CGGradient(colorsSpace: cs, colors: [rgb(0x1C1C1C), rgb(0x050505)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: S), end: CGPoint(x: S, y: 0), options: [])

// Soft white glow behind the mark.
let glow = CGGradient(colorsSpace: cs, colors: [rgb(0xFFFFFF, 0.13), rgb(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: S * 0.5, y: S * 0.47), startRadius: 0,
                       endCenter: CGPoint(x: S * 0.5, y: S * 0.47), endRadius: S * 0.48, options: [])

// Rounded "frame" (a video clip) outline.
let frame = CGRect(x: S * 0.20, y: S * 0.25, width: S * 0.60, height: S * 0.46)
ctx.setStrokeColor(rgb(0xF5F6F7, 0.92))
ctx.setLineWidth(S * 0.035)
ctx.addPath(CGPath(roundedRect: frame, cornerWidth: S * 0.09, cornerHeight: S * 0.09, transform: nil))
ctx.strokePath()

// Play triangle with an upward "lift" (white gradient).
let tri = CGMutablePath()
let cx = S * 0.515, cy = S * 0.48, r = S * 0.13
tri.move(to: CGPoint(x: cx - r * 0.75, y: cy + r))
tri.addLine(to: CGPoint(x: cx + r * 1.05, y: cy))
tri.addLine(to: CGPoint(x: cx - r * 0.75, y: cy - r))
tri.closeSubpath()
ctx.saveGState()
ctx.addPath(tri)
ctx.clip()
let white = CGGradient(colorsSpace: cs, colors: [rgb(0xFFFFFF), rgb(0xCFCFCF)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(white, start: CGPoint(x: 0, y: cy + r), end: CGPoint(x: 0, y: cy - r), options: [])
ctx.restoreGState()

// Sparkle (four-point star) at the top-right corner of the frame.
func sparkle(_ c: CGPoint, _ R: CGFloat, _ color: CGColor) {
    let p = CGMutablePath()
    let k = R * 0.22
    p.move(to: CGPoint(x: c.x, y: c.y + R))
    p.addQuadCurve(to: CGPoint(x: c.x + R, y: c.y), control: CGPoint(x: c.x + k, y: c.y + k))
    p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - R), control: CGPoint(x: c.x + k, y: c.y - k))
    p.addQuadCurve(to: CGPoint(x: c.x - R, y: c.y), control: CGPoint(x: c.x - k, y: c.y - k))
    p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + R), control: CGPoint(x: c.x - k, y: c.y + k))
    ctx.setFillColor(color)
    ctx.addPath(p)
    ctx.fillPath()
}
sparkle(CGPoint(x: S * 0.78, y: S * 0.73), S * 0.10, rgb(0xFFFFFF))
sparkle(CGPoint(x: S * 0.68, y: S * 0.83), S * 0.045, rgb(0xF5F6F7, 0.9))

// Underline "lift" bar.
ctx.setFillColor(rgb(0xFFFFFF))
ctx.addPath(CGPath(roundedRect: CGRect(x: S * 0.34, y: S * 0.15, width: S * 0.32, height: S * 0.035),
                   cornerWidth: S * 0.0175, cornerHeight: S * 0.0175, transform: nil))
ctx.fillPath()

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
