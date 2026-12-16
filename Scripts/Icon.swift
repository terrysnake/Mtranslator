// Run with "swift Scripts/Icon.swift" to regenerate Resources/AppIcon.icns.
import AppKit

let directory = URL(fileURLWithPath: ".build/AppIcon.iconset")
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                     isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: image)!
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: CGFloat(pixels)/1024, y: CGFloat(pixels)/1024)
        let rect = CGRect(x: 99, y: 99, width: 826, height: 826)
        let plate = NSBezierPath(roundedRect: rect, xRadius: 196, yRadius: 196)
        context.cgContext.saveGState()
        context.cgContext.setShadow(offset: CGSize(width: 0, height: -17), blur: 31,
                                     color: NSColor.black.withAlphaComponent(0.27).cgColor)
        NSColor.white.setFill()
        plate.fill()
        context.cgContext.restoreGState()
        NSGradient(colors: [NSColor(srgbRed: 0.21, green: 0.61, blue: 1, alpha: 1),
                            NSColor(srgbRed: 0.31, green: 0.33, blue: 0.95, alpha: 1),
                            NSColor(srgbRed: 0.49, green: 0.21, blue: 0.9, alpha: 1)])!.draw(in: plate, angle: -52)
        NSColor.white.withAlphaComponent(0.25).setStroke()
        plate.lineWidth = 5
        plate.stroke()
        context.cgContext.setShadow(offset: CGSize(width: 0, height: -9), blur: 22,
                                     color: NSColor.black.withAlphaComponent(0.14).cgColor)
        NSColor.white.setFill()
        for (index, height) in [171, 342, 511, 269, 422, 196].enumerated() {
            NSBezierPath(roundedRect: NSRect(x: 213 + index * 105, y: 512-height/2, width: 73, height: height),
                         xRadius: 36.5, yRadius: 36.5).fill()
        }
        context.flushGraphics()
        NSGraphicsContext.current = nil
        let filename = "icon_\(size)x\(size)\(scale == 1 ? "" : "@2x").png"
        try image.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(filename))
    }
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", directory.path, "-o", "Resources/AppIcon.icns"]
try iconutil.run()
iconutil.waitUntilExit()
exit(iconutil.terminationStatus)
