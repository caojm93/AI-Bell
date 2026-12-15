#!/usr/bin/env swift
import AppKit

// The two SVG layers are also used directly by Icon Composer in the Mac target.
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let files = ["bell", "chime"].map { root.appendingPathComponent("AIBell/AppIcon.icon/Assets/\($0).svg") }
let layers = try files.map { file -> NSImage in
    guard let image = NSImage(data: try Data(contentsOf: file)) else { throw CocoaError(.fileReadCorruptFile) }
    return image
}
for size in [1024, 512, 192] {
    let bounds = NSRect(x: 0, y: 0, width: size, height: size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGradient(starting: NSColor(srgbRed: 0.20, green: 0.44, blue: 1, alpha: 1),
               ending: NSColor(srgbRed: 0.055, green: 0.11, blue: 0.56, alpha: 1))!
        .draw(in: bounds, angle: -65)
    NSGraphicsContext.current?.imageInterpolation = .high
    for layer in layers {
        let inset = CGFloat(size) * 0.035
        layer.draw(in: bounds.insetBy(dx: inset, dy: inset))
    }
    NSGraphicsContext.restoreGraphicsState()
    let path = size == 1024 ? "docs/images/app-icon.png" : "cloud-sync/public/icon-\(size).png"
    try rep.representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent(path))
}
