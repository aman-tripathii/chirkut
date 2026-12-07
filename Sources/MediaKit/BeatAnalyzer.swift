import Accelerate
import Foundation

/// Turns sound into five bar heights (0...1), bass first, about 23 times a second. Holds only the
/// last 2048 samples in memory. Used from one audio queue at a time.
public final class BeatAnalyzer: @unchecked Sendable {
    public static let bars = 5
    /// Band edges in Hz: kick and bass, low mids, voice, presence, cymbals.
    static let edges: [Float] = [40, 150, 450, 1500, 4500, 12000]
    static let size = 2048
    private static let log2n = vDSP_Length(11)

    private let setup = vDSP_create_fftsetup(BeatAnalyzer.log2n, FFTRadix(kFFTRadix2))!
    private let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: BeatAnalyzer.size, isHalfWindow: false)
    private let bins: [Range<Int>]
    private let frameSeconds: Float
    private var samples = [Float](repeating: 0, count: BeatAnalyzer.size)
    private var filled = 0
    /// The loudest each band has been lately, in dB, so quiet songs move the bars too.
    private var peaks = [Float](repeating: -60, count: BeatAnalyzer.bars)
    private var levels = [Float](repeating: 0, count: BeatAnalyzer.bars)

    public init(sampleRate: Double) {
        let hertz = Float(sampleRate) / Float(Self.size)
        bins = zip(Self.edges, Self.edges.dropFirst()).map { low, high in
            let first = min(max(1, Int((low / hertz).rounded())), Self.size / 2 - 1)
            return first..<min(max(first + 1, Int((high / hertz).rounded())), Self.size / 2)
        }
        frameSeconds = Float(Self.size) / Float(sampleRate)
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    /// Adds one channel's samples (`stride` apart). Returns new levels each time a frame fills; nil
    /// otherwise, and nil for a frame of pure silence (nothing playing, or no permission).
    public func feed(_ input: UnsafePointer<Float>, count: Int, stride: Int = 1) -> [Float]? {
        var result: [Float]?
        for i in 0..<count {
            samples[filled] = input[i * stride]
            filled += 1
            if filled == Self.size {
                filled = 0
                result = analyse() ?? result
            }
        }
        return result
    }

    private func analyse() -> [Float]? {
        guard vDSP.maximumMagnitude(samples) > 0 else { return nil }
        let windowed = vDSP.multiply(samples, window)
        let half = Self.size / 2
        var real = [Float](repeating: 0, count: half), imaginary = real, power = real
        real.withUnsafeMutableBufferPointer { real in
            imaginary.withUnsafeMutableBufferPointer { imaginary in
                var split = DSPSplitComplex(realp: real.baseAddress!, imagp: imaginary.baseAddress!)
                windowed.withUnsafeBytes {
                    vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half))
                }
                vDSP_fft_zrip(setup, &split, 1, Self.log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(half))
            }
        }
        for band in 0..<Self.bars {
            let mean = vDSP.mean(power[bins[band]]) / Float(Self.size * Self.size)
            let decibels = 10 * log10(mean + 1e-12)
            peaks[band] = max(decibels, peaks[band] - 3 * frameSeconds, -75)
            // The top 18 dB of the band's recent range fills the bar: beats stand out.
            let level = min(max((decibels - peaks[band] + 18) / 18, 0), 1)
            // Up at once, down over about a third of a second.
            levels[band] = max(level, levels[band] - 3 * frameSeconds)
        }
        return levels
    }
}
