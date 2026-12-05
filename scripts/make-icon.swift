import AppKit

// Draws the app icon (globe + lock on a blue gradient) at every size macOS needs: swift scripts/make-icon.swift OUT.iconset
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

func symbol(_ name: String, pointSize: CGFloat, weight: NSFont.Weight) -> NSImage? {
    let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
    return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
}

func tinted(_ image: NSImage, _ color: NSColor) -> NSImage {
    let out = NSImage(size: image.size)
    out.lockFocus()
    image.draw(at: .zero, from: .zero, operation: .sourceOver, fraction: 1)
    color.set()
    NSRect(origin: .zero, size: image.size).fill(using: .sourceAtop)
    out.unlockFocus()
    return out
}

func render(pixels: Int, to path: String) {
    let s = CGFloat(pixels)
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0),
          let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx

    let inset = s * 0.05
    let rect = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let path = NSBezierPath(roundedRect: rect, xRadius: s * 0.2, yRadius: s * 0.2)
    NSGradient(starting: NSColor(calibratedRed: 0.20, green: 0.52, blue: 0.98, alpha: 1),
               ending: NSColor(calibratedRed: 0.36, green: 0.22, blue: 0.86, alpha: 1))?.draw(in: path, angle: -60)

    if let globe = symbol("globe", pointSize: s * 0.52, weight: .regular) {
        let g = tinted(globe, .white)
        g.draw(at: NSPoint(x: (s - g.size.width) / 2, y: (s - g.size.height) / 2 + s * 0.02), from: .zero, operation: .sourceOver, fraction: 0.96)
    }
    let badge = NSRect(x: s * 0.56, y: s * 0.17, width: s * 0.27, height: s * 0.27)
    NSColor.white.setFill()
    NSBezierPath(ovalIn: badge).fill()
    if let lock = symbol("lock.fill", pointSize: s * 0.15, weight: .bold) {
        let l = tinted(lock, NSColor(calibratedRed: 0.28, green: 0.30, blue: 0.90, alpha: 1))
        l.draw(at: NSPoint(x: badge.midX - l.size.width / 2, y: badge.midY - l.size.height / 2), from: .zero, operation: .sourceOver, fraction: 1)
    }
    NSGraphicsContext.restoreGraphicsState()
    if let png = rep.representation(using: .png, properties: [:]) { try? png.write(to: URL(fileURLWithPath: path)) }
}

let sizes: [(name: String, px: Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, px) in sizes { render(pixels: px, to: "\(outDir)/\(name).png") }
