// Renders Chirkut's app icon into an .iconset folder for `iconutil`.
//
//   swift scripts/make-icon.swift <output.iconset>
//
// design/icon/app-icon.png (the character, cut out by design/icon/cut.swift) from 64 px up, and the
// simplified design/icon/app-icon-small.svg below that.
import AppKit

let arguments = CommandLine.arguments
guard arguments.count == 2, let large = NSImage(contentsOfFile: "design/icon/app-icon.png"),
      let small = NSImage(contentsOfFile: "design/icon/app-icon-small.svg") else {
    FileHandle.standardError.write(Data("usage (from the repository root): make-icon.swift <output.iconset>\n".utf8))
    exit(64)
}
let output = URL(fileURLWithPath: arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func render(size: Int) -> Data? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    ), let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    (size >= 64 ? large : small).draw(in: NSRect(x: 0, y: 0, width: size, height: size))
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
