// Renders Chirkut's placeholder app icon into an .iconset folder for `iconutil`.
//
//   swift scripts/make-icon.swift <output.iconset>
//
// A white bird on a black rounded square: the island's own colours. Replace with designed art
// before the first public release.
import AppKit

let arguments = CommandLine.arguments
guard arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: make-icon.swift <output.iconset>\n".utf8))
    exit(64)
}
let output = URL(fileURLWithPath: arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func render(size: Int) -> Data? {
    let pixels = CGFloat(size)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    ) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // macOS icon grid: the shape sits inside a ~10% margin with ~22% corner radius.
    let inset = pixels * 0.1
    let shape = NSRect(x: inset, y: inset, width: pixels - 2 * inset, height: pixels - 2 * inset)
    NSColor.black.setFill()
    NSBezierPath(roundedRect: shape, xRadius: shape.width * 0.225, yRadius: shape.width * 0.225).fill()

    let config = NSImage.SymbolConfiguration(pointSize: shape.width * 0.5, weight: .semibold)
        .applying(.init(paletteColors: [.white]))
    if let bird = NSImage(systemSymbolName: "bird.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(config) {
        let birdSize = bird.size
        let origin = NSPoint(x: shape.midX - birdSize.width / 2, y: shape.midY - birdSize.height / 2)
        bird.draw(in: NSRect(origin: origin, size: birdSize))
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        guard let png = render(size: base * scale) else { exit(1) }
        try png.write(to: output.appendingPathComponent(name))
    }
}
