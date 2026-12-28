import AppKit
// Draws the app icon: a waveform over piano keys. Usage: swift icon.swift out.iconset
let out = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
for (size, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let px = size * scale, s = CGFloat(px) / 1024
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform(); t.scale(by: s); t.concat()
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    tile.addClip()
    NSColor(red: 0.09, green: 0.16, blue: 0.2, alpha: 1).setFill(); tile.fill()
    NSColor(red: 0.96, green: 0.95, blue: 0.91, alpha: 1).setFill()
    for i in 0..<5 { NSBezierPath(rect: NSRect(x: 100 + CGFloat(i) * 164.8 + 5, y: 100, width: 154.8, height: 380)).fill() }
    NSColor(red: 0.09, green: 0.16, blue: 0.2, alpha: 1).setFill()
    for i in [1, 2, 4] { NSBezierPath(rect: NSRect(x: 100 + CGFloat(i) * 164.8 - 48, y: 250, width: 96, height: 230)).fill() }
    NSColor(red: 1, green: 0.6, blue: 0.2, alpha: 1).setFill()
    for (i, h) in [70, 150, 250, 180, 280, 210, 120, 170, 60].enumerated() {
        NSBezierPath(roundedRect: NSRect(x: 196 + CGFloat(i) * 74, y: 695 - CGFloat(h) / 2, width: 40, height: CGFloat(h)), xRadius: 20, yRadius: 20).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out + "/" + name))
}
