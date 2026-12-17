// Renders Resources/AppIcon.icns: a light grey squircle with a graphite italic "m".
import AppKit

func render(_ size: CGFloat) -> NSImage {
    let img = NSImage(size: NSSize(width: size, height: size))
    img.lockFocus()
    let inset = size * 0.1
    let rect = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let path = NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.225, yRadius: rect.width * 0.225)
    NSGradient(colors: [NSColor(red: 0.975, green: 0.975, blue: 0.968, alpha: 1), NSColor(red: 0.875, green: 0.875, blue: 0.865, alpha: 1)])!
        .draw(in: path, angle: -90)
    // Ember glow
    NSGraphicsContext.saveGraphicsState()
    path.addClip()
    let glow = NSGradient(colors: [NSColor(white: 1, alpha: 0.7), NSColor(white: 1, alpha: 0)])!
    glow.draw(fromCenter: NSPoint(x: rect.midX, y: rect.maxY - rect.height * 0.1), radius: 0,
              toCenter: NSPoint(x: rect.midX, y: rect.maxY - rect.height * 0.1), radius: rect.width * 0.7, options: [])
    NSGraphicsContext.restoreGraphicsState()
    NSColor(white: 0, alpha: 0.08).setStroke()
    path.lineWidth = max(1, size * 0.004); path.stroke()

    let font = NSFont(name: "Times New Roman Italic", size: rect.height * 0.74) ?? NSFont.systemFont(ofSize: rect.height * 0.7)
    let shadow = NSShadow(); shadow.shadowColor = NSColor(white: 0, alpha: 0.18); shadow.shadowBlurRadius = size * 0.02; shadow.shadowOffset = NSSize(width: 0, height: -size * 0.01)
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(red: 0.086, green: 0.086, blue: 0.094, alpha: 1), .shadow: shadow]
    let s = NSAttributedString(string: "m", attributes: attrs)
    let b = s.size()
    s.draw(at: NSPoint(x: rect.midX - b.width / 2, y: rect.midY - b.height / 2 + rect.height * 0.04))
    img.unlockFocus()
    return img
}

let out = CommandLine.arguments[1]
let set = out + "/AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256),
                   ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: px, height: px)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    render(CGFloat(px)).draw(in: NSRect(x: 0, y: 0, width: px, height: px))
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(set)/icon_\(name).png"))
}
