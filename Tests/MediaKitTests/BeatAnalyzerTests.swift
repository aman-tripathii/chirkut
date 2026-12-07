import Foundation
import Testing
@testable import MediaKit

@Suite("Beat levels")
struct BeatAnalyzerTests {
    private func tone(_ hertz: Float, _ volume: Float, frames: Int = 4) -> [Float] {
        (0..<(BeatAnalyzer.size * frames)).map { volume * sin(2 * .pi * hertz * Float($0) / 48000) }
    }
    private func feed(_ analyzer: BeatAnalyzer, _ samples: [Float], stride: Int = 1) -> [Float]? {
        samples.withUnsafeBufferPointer { analyzer.feed($0.baseAddress!, count: samples.count / stride, stride: stride) }
    }

    @Test("Bass lifts the first bar, treble the last")
    func bands() throws {
        let bass = try #require(feed(BeatAnalyzer(sampleRate: 48000), tone(80, 0.5)))
        #expect(bass[0] > 0.9 && bass[4] < 0.1)
        let treble = try #require(feed(BeatAnalyzer(sampleRate: 48000), tone(8000, 0.5)))
        #expect(treble[4] > 0.9 && treble[0] < 0.1)
    }

    @Test("A quiet song moves the bars as much as a loud one; a drop after a beat falls")
    func adapts() throws {
        let quiet = BeatAnalyzer(sampleRate: 48000)
        #expect(try #require(feed(quiet, tone(80, 0.02)))[0] > 0.9)
        #expect(try #require(feed(quiet, tone(80, 0.001, frames: 10)))[0] < 0.3)
    }

    @Test("Silence reports nothing; stereo is read one channel at a time; rates from calls to studio work")
    func input() {
        #expect(feed(BeatAnalyzer(sampleRate: 48000), [Float](repeating: 0, count: 8192)) == nil)
        let stereo: [Float] = tone(80, 0.5).flatMap { (sample: Float) -> [Float] in [sample, 0] }
        #expect((feed(BeatAnalyzer(sampleRate: 48000), stereo, stride: 2)?[0] ?? 0) > 0.9)
        for rate in [8000.0, 16000, 44100, 192_000] { #expect(feed(BeatAnalyzer(sampleRate: rate), tone(300, 0.5)) != nil) }
    }

    @Test("Only the music app and its helpers are listened to")
    func processes() {
        #expect(AudioTap.belongs("com.spotify.client", to: "com.spotify.client"))
        #expect(AudioTap.belongs("com.google.Chrome.helper", to: "com.google.Chrome"))
        #expect(AudioTap.belongs("com.apple.WebKit.GPU", to: "com.apple.Safari"))
        #expect(!AudioTap.belongs("com.google.ChromeRemoteDesktop", to: "com.google.Chrome"))
        #expect(!AudioTap.belongs("us.zoom.xos", to: "com.spotify.client"))
    }
}
