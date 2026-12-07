import AppKit

// Keep the image content proportional while exercising wide and tall media bounds.
let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let sourceURL = directory.appendingPathComponent("../../mobile/assets/icon.png").standardizedFileURL
let data = try Data(contentsOf: sourceURL)
guard let source = NSImage(data: data), let pixels = NSBitmapImageRep(data: data) else { fatalError("Missing fixture source") }
let background = pixels.colorAt(x: 0, y: 0) ?? .clear
for (name, width, height) in [("landscape", 640, 160), ("portrait", 160, 640)] {
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
        let context = NSGraphicsContext(bitmapImageRep: bitmap) else { fatalError("Cannot draw fixture") }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    background.setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()
    let scale = min(CGFloat(width) / source.size.width, CGFloat(height) / source.size.height)
    let size = CGSize(width: source.size.width * scale, height: source.size.height * scale)
    source.draw(in: NSRect(x: (CGFloat(width) - size.width) / 2, y: (CGFloat(height) - size.height) / 2,
        width: size.width, height: size.height), from: .zero, operation: .sourceOver, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    guard let png = bitmap.representation(using: .png, properties: [:]) else { fatalError("Cannot encode fixture") }
    try png.write(to: directory.appendingPathComponent(name + ".png"))
    print("Generated \(name): \(width) × \(height)")
}
