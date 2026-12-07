// Cuts the app icon art (a tile on white) out of its background and saves a 1024 px master with
// transparent corners and a soft shadow.
//
//   swift design/icon/cut.swift <art.png> design/icon/app-icon.png
import AppKit

let art = NSBitmapImageRep(data: try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))!
let side = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
let context = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = context
context.imageInterpolation = .high

/// The tile's outline: a superellipse, like the art's own, just inside its edge.
let tile = CGMutablePath()
let half = 407.0
for i in 0...720 {
    let a = Double(i) / 720 * 2 * .pi, c = cos(a), s = sin(a)
    let point = CGPoint(x: 512 + half * copysign(pow(abs(c), 0.4), c), y: 512 + half * copysign(pow(abs(s), 0.4), s))
    if i == 0 { tile.move(to: point) } else { tile.addLine(to: point) }
}
tile.closeSubpath()

let cg = context.cgContext
cg.saveGState()
cg.setShadow(offset: CGSize(width: 0, height: -10), blur: 22, color: CGColor(gray: 0, alpha: 0.32))
cg.addPath(tile)
cg.setFillColor(CGColor(red: 0.8, green: 0.73, blue: 0.64, alpha: 1))
cg.fillPath()
cg.restoreGState()
cg.addPath(tile)
cg.clip()
art.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
context.flushGraphics()
try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
