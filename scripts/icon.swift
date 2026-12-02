// Draws the app icon into an .iconset folder: swift icon.swift <out.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: 1)
}

for (name, px) in [16, 32, 128, 256, 512].flatMap({ [("icon_\($0)x\($0)", $0), ("icon_\($0)x\($0)@2x", $0 * 2)] }) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    color(0x262220).setFill()
    NSBezierPath(roundedRect: NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8), xRadius: s * 0.18, yRadius: s * 0.18).fill()
    // A gauge: cream track, orange fill about two thirds round.
    for (hex, end) in [(0x4a4440, -45.0), (0xd97757, 45.0)] {
        let arc = NSBezierPath()
        arc.appendArc(withCenter: NSPoint(x: s / 2, y: s * 0.47), radius: s * 0.23, startAngle: 225, endAngle: end, clockwise: true)
        arc.lineWidth = s * 0.085
        arc.lineCapStyle = .round
        color(hex).setStroke()
        arc.stroke()
    }
    color(0xf5f0eb).setFill()
    NSBezierPath(ovalIn: NSRect(x: s * 0.455, y: s * 0.425, width: s * 0.09, height: s * 0.09)).fill()
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("\(name).png"))
}
