// Generates AppIcon.iconset (run: swift tools/make_icon.swift <outdir>)
import AppKit

func draw(size: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let s = CGFloat(size)
    let rect = NSRect(x: s * 0.06, y: s * 0.06, width: s * 0.88, height: s * 0.88)

    // Squircle background
    let bg = NSBezierPath(roundedRect: rect, xRadius: s * 0.2, yRadius: s * 0.2)
    NSGradient(colors: [NSColor(red: 0.07, green: 0.10, blue: 0.22, alpha: 1),
                        NSColor(red: 0.04, green: 0.30, blue: 0.36, alpha: 1)])!.draw(in: bg, angle: -60)

    let c = NSPoint(x: s / 2, y: s / 2)
    func arc(_ radius: CGFloat, _ width: CGFloat, from a: CGFloat, to b: CGFloat, _ color: NSColor) {
        let p = NSBezierPath()
        p.appendArc(withCenter: c, radius: radius, startAngle: a, endAngle: b, clockwise: true)
        p.lineWidth = width; p.lineCapStyle = .round
        color.setStroke(); p.stroke()
    }
    let track = NSColor(white: 1, alpha: 0.10)
    let active = NSColor(red: 0.20, green: 0.80, blue: 0.58, alpha: 1)
    let background = NSColor(red: 0.55, green: 0.48, blue: 0.98, alpha: 1)

    // Outer ring = active time, inner ring = background time
    arc(s * 0.30, s * 0.075, from: 0, to: 360, track)
    arc(s * 0.30, s * 0.075, from: 90, to: -130, active)
    arc(s * 0.18, s * 0.075, from: 0, to: 360, track)
    arc(s * 0.18, s * 0.075, from: 90, to: -40, background)

    // Centre dot
    NSColor.white.setFill()
    NSBezierPath(ovalIn: NSRect(x: c.x - s * 0.035, y: c.y - s * 0.035, width: s * 0.07, height: s * 0.07)).fill()
    NSGraphicsContext.current = nil
    return rep
}

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = base * scale
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try! draw(size: px).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/\(name)"))
    }
}
print("iconset written to \(out)")
