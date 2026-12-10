import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import NotchShell

/// The meter's colours from album art.
@Suite("Album art colours")
struct ArtPaletteTests {
    /// A test image: vertical stripes of the given colours (sRGB 0…1), with their share of the width.
    private func image(_ stripes: [((Double, Double, Double), Double)]) -> CGImage {
        let size = 64
        let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        var x = 0.0
        for ((r, g, b), share) in stripes {
            context.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
            context.fill(CGRect(x: x, y: 0, width: share * Double(size), height: Double(size)))
            x += share * Double(size)
        }
        return context.makeImage()!
    }

    private func png(_ image: CGImage) -> Data {
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
        return data as Data
    }

    @Test("A red and blue cover gives red and blue, the bigger one first")
    func twoColours() throws {
        let colours = try #require(ArtPalette.colours(in: image([((0.9, 0.1, 0.1), 0.6), ((0.1, 0.2, 0.9), 0.4)])))
        #expect(colours.count == 2)
        #expect(ArtPalette.distance(colours[0].hue, 0) < 10)
        #expect(ArtPalette.distance(colours[1].hue, 230) < 15)
    }

    @Test("Black-and-white or grey art gives no colours, so the bars stay white")
    func monochrome() {
        #expect(ArtPalette.colours(in: image([((0, 0, 0), 0.5), ((1, 1, 1), 0.3), ((0.5, 0.5, 0.5), 0.2)])) == nil)
        #expect(ArtPalette.colours(from: nil) == nil)
        #expect(ArtPalette.colours(from: Data("not an image".utf8)) == nil)
    }

    @Test("Dark colours are lifted so they read on the black notch")
    func readable() throws {
        let colours = try #require(ArtPalette.colours(in: image([((0.35, 0.05, 0.4), 1)])))
        #expect(colours.allSatisfy { $0.brightness >= 0.85 && $0.saturation <= 0.85 })
    }

    @Test("Shades of one hue are one colour; a speck of colour is ignored; never more than three")
    func merging() throws {
        let shades = try #require(ArtPalette.colours(in: image([((0.9, 0.2, 0.1), 0.5), ((0.8, 0.25, 0.15), 0.5)])))
        #expect(shades.count == 1)
        #expect(ArtPalette.colours(in: image([((0, 0, 0), 0.98), ((0, 1, 0), 0.02)])) == nil)
        let rainbow = try #require(ArtPalette.colours(in: image([((1, 0, 0), 0.2), ((1, 1, 0), 0.2), ((0, 1, 0), 0.2), ((0, 0, 1), 0.2), ((1, 0, 1), 0.2)])))
        #expect(rainbow.count == 3)
    }

    @Test("Real image data goes through the same path")
    func fromData() throws {
        let colours = try #require(ArtPalette.colours(from: png(image([((0.1, 0.7, 0.3), 1)]))))
        #expect(ArtPalette.distance(colours[0].hue, 140) < 15)
    }
}

@Suite("Album art colours on the bars")
@MainActor
struct ArtPaletteBarsTests {
    @Test("Playing with colourful art the bars take its colours; paused or without art they are white")
    func bars() {
        let red = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), blue = CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
        let white = RhythmBars.BarsView.colours(playing: true, palette: nil)
        #expect(white.count == 2 && white.allSatisfy { $0.components?.allSatisfy { $0 > 0.99 } == true })
        #expect(RhythmBars.BarsView.colours(playing: true, palette: [red, blue]) == [red, blue])
        #expect(RhythmBars.BarsView.colours(playing: false, palette: [red, blue]) == white)
        #expect(RhythmBars.BarsView.colours(playing: true, palette: [red]).count == 2)
    }
}

/// "Move with the music" lost the colours, and still bars looked flat (2026-12-10).
@Suite("Meter colours and shape, every mode")
@MainActor
struct MeterModesTests {
    private func redPNG() -> Data {
        let context = CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 0.9, green: 0.1, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, context.makeImage()!, nil)
        CGImageDestinationFinalize(dest)
        return data as Data
    }

    private func isWhite(_ colours: [CGColor]) -> Bool { colours.allSatisfy { $0.components?.allSatisfy { $0 > 0.99 } == true } }

    @Test("The real-beat bars take the cover's colours too, and go back to white without art")
    func beatBars() {
        let view = BeatBars.BarsView()
        #expect(isWhite(view.barColours))
        view.paint(redPNG())
        #expect(!isWhite(view.barColours) && !view.barColours.isEmpty)
        view.paint(nil)
        #expect(isWhite(view.barColours))
        view.stop()
    }

    @Test("Standing still, the bars keep a varied shape for every song, in range")
    func stillShape() {
        var shapes = Set<[Double]>()
        for index in 0..<300 {
            let shape = RhythmBars.shape(RhythmBars.beats(seed: "song \(index)"))
            #expect(shape.count == RhythmBars.count)
            #expect(shape.allSatisfy { $0 >= 0.3 && $0 <= 1 })
            #expect((shape.max()! - shape.min()!) >= 0.15, "too flat: \(shape)")
            shapes.insert(shape)
        }
        #expect(shapes.count == 300)
    }
}
