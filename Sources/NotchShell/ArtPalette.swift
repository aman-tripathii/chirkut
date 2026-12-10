import CoreGraphics
import Foundation
import ImageIO

/// The few colours that stand out in a song's artwork, for the level meter. Black-and-white or
/// washed-out art gives none, so the meter stays white rather than turning a muddy grey.
enum ArtPalette {
    /// Longest side the artwork is shrunk to before counting. Enough to find the main colours.
    static let side = 32
    /// Hues closer than this (in degrees) count as one colour.
    static let apart = 35.0

    struct Colour: Equatable {
        var hue: Double, saturation: Double, brightness: Double
        var cgColor: CGColor {
            let (r, g, b) = Self.rgb(hue, saturation, brightness)
            return CGColor(srgbRed: r, green: g, blue: b, alpha: 1)
        }

        static func rgb(_ h: Double, _ s: Double, _ v: Double) -> (Double, Double, Double) {
            let c = v * s, x = c * (1 - abs((h / 60).truncatingRemainder(dividingBy: 2) - 1)), m = v - c
            let (r, g, b): (Double, Double, Double) = switch Int(h / 60) % 6 {
            case 0: (c, x, 0)
            case 1: (x, c, 0)
            case 2: (0, c, x)
            case 3: (0, x, c)
            case 4: (x, 0, c)
            default: (c, 0, x)
            }
            return (r + m, g + m, b + m)
        }
    }

    /// Up to three colours, strongest first, each bright enough to read on black. Nil when the
    /// art is missing, unreadable, or has no colour worth showing.
    static func colours(from data: Data?) -> [Colour]? {
        guard let data, let image = thumbnail(data) else { return nil }
        return colours(in: image)
    }

    static func colours(in image: CGImage) -> [Colour]? {
        let width = side, height = side
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        // 36 hue bins of 10°. Each pixel weighs its saturation, so grey counts for nothing.
        var weight = [Double](repeating: 0, count: 36)
        var sums = [(h: Double, s: Double, v: Double)](repeating: (0, 0, 0), count: 36)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let (h, s, v) = hsv(Double(pixels[i]) / 255, Double(pixels[i + 1]) / 255, Double(pixels[i + 2]) / 255)
            guard s > 0.25, v > 0.2 else { continue }
            let bin = min(Int(h / 10), 35), w = s * v
            weight[bin] += w
            sums[bin].h += h * w; sums[bin].s += s * w; sums[bin].v += v * w
        }
        let total = Double(width * height)
        var picked: [Colour] = []
        for bin in weight.indices.sorted(by: { weight[$0] > weight[$1] }) {
            // A colour has to cover a little of the art (about 3% at full strength) to count.
            guard weight[bin] / total > 0.03, picked.count < 3 else { break }
            let w = weight[bin]
            let hue = sums[bin].h / w
            guard picked.allSatisfy({ distance($0.hue, hue) >= apart }) else { continue }
            // Readable on the black notch: lifted, and never so pale it reads as white.
            picked.append(Colour(hue: hue, saturation: min(max(sums[bin].s / w, 0.45), 0.85), brightness: max(sums[bin].v / w, 0.85)))
        }
        return picked.isEmpty ? nil : picked
    }

    private static func thumbnail(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceThumbnailMaxPixelSize: side * 2]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func hsv(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let high = max(r, g, b), low = min(r, g, b), d = high - low
        var h = 0.0
        if d > 0 {
            if high == r { h = 60 * ((g - b) / d).truncatingRemainder(dividingBy: 6) }
            else if high == g { h = 60 * ((b - r) / d + 2) }
            else { h = 60 * ((r - g) / d + 4) }
        }
        if h < 0 { h += 360 }
        return (h, high == 0 ? 0 : d / high, high)
    }

    static func distance(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return min(d, 360 - d)
    }
}
