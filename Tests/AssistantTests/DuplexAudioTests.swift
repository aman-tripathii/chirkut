import AVFoundation
import Foundation
import Speech
import Synchronization
import Testing
@testable import Assistant

@Suite("Talking over Chirkut")
struct DuplexAudioTests {
    private static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!

    /// A tenth of a second of a tone at this loudness (RMS).
    private static func chunk(_ level: Float) -> AVAudioPCMBuffer {
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600)!
        buffer.frameLength = 1600
        let peak: Float = level * Float(2).squareRoot()
        let samples = buffer.floatChannelData![0]
        for k in 0..<1600 { samples[k] = peak * sin(Float(k) * 0.2) }
        return buffer
    }

    private final class Count: Sendable { let value = Mutex(0) }

    private static func ear() -> (WakeEar, Count) {
        let (_, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        // As the recogniser asks for it: 16-bit.
        let wanted = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
        let ear = WakeEar(output: wanted, continuation: continuation) { _, _, _ in }
        let count = Count()
        ear.onVoice = { count.value.withLock { $0 += 1 } }
        return (ear, count)
    }

    /// Measured 2026-12-09: what echo cancelling leaves of a reply is 0.003 to 0.006, with single
    /// tenths of a second up to 0.04.
    @Test("What is left of its own voice does not count as the user")
    func echoRemains() {
        let (ear, count) = Self.ear()
        // A quiet room first (echo cancelling also takes out its hum), then Chirkut talks.
        for _ in 0..<20 { ear.hear(Self.chunk(0.001)) }
        for k in 0..<60 { ear.hear(Self.chunk(k % 10 == 3 ? 0.04 : 0.006)) }
        #expect(count.value.withLock { $0 } == 0)
    }

    @Test("Half a second of a voice does, once")
    func voice() {
        let (ear, count) = Self.ear()
        for _ in 0..<20 { ear.hear(Self.chunk(0.004)) }
        for k in 0..<12 { ear.hear(Self.chunk(k == 4 ? 0.006 : 0.02)) }
        #expect(count.value.withLock { $0 } == 1)
        for _ in 0..<30 { ear.hear(Self.chunk(0.003)) }
        for _ in 0..<8 { ear.hear(Self.chunk(0.02)) }
        #expect(count.value.withLock { $0 } == 2)
    }

    @Test("Only the chosen microphone path is heard")
    func onePath() {
        let (ear, count) = Self.ear()
        ear.takesDuplex = true
        for _ in 0..<10 { ear.hear(Self.chunk(0.03), fromDuplex: false) }
        #expect(count.value.withLock { $0 } == 0)
        for _ in 0..<10 { ear.hear(Self.chunk(0.03), fromDuplex: true) }
        #expect(count.value.withLock { $0 } == 1)
    }

    @Test("Any voice's rate is played at the engine's own, and lasts as long")
    func resampled() {
        let samples = [Float](repeating: 0.1, count: 44100)
        let buffer = DuplexAudio.buffer(samples, rate: 44100)
        #expect(buffer?.format.sampleRate == DuplexAudio.rate)
        #expect(abs(Double(buffer?.frameLength ?? 0) - DuplexAudio.rate) < 600)
        #expect(DuplexAudio.buffer([], rate: 44100) == nil)
    }

    @Test("The sound of a phrase is kept for a second look, then let go")
    func phrase() {
        let (ear, _) = Self.ear()
        ear.hearsEverything = true
        for _ in 0..<10 { ear.hear(Self.chunk(0.02)) }
        let kept = ear.takePhrase()
        #expect(kept.count == 16000)
        #expect(abs((kept.map { $0 * $0 }.reduce(0, +) / Float(kept.count)).squareRoot() - 0.02) < 0.002)
        #expect(ear.takePhrase().isEmpty)
    }

    /// 2026-12-09: the second recogniser got a whole answer's worth of room talk with the sentence.
    @Test("Only the sound from just before the words began is handed over")
    func phraseFromWords() {
        let (ear, _) = Self.ear()
        ear.hearsEverything = true
        for _ in 0..<50 { ear.hear(Self.chunk(0.01)) }
        for _ in 0..<20 { ear.hear(Self.chunk(0.03)) }
        let kept = ear.takePhrase(from: 5.0)
        #expect(abs(kept.count - Int(2.25 * 16000)) < 1600)
    }

    @Test("At most twelve seconds are kept")
    func phraseCap() {
        let (ear, _) = Self.ear()
        ear.hearsEverything = true
        for _ in 0..<200 { ear.hear(Self.chunk(0.02)) }
        #expect(ear.takePhrase().count == 12 * 16000)
    }
}

@Suite("Small listening guards")
struct ListeningGuardTests {
    /// While Chirkut's own voice plays, the room's noise is not learned from it.
    @Test("The noise level is held while Chirkut speaks")
    func noiseHeld() {
        var gate = SpeechGate()
        for _ in 0..<100 { _ = gate.hear(0.002, seconds: 0.1) }
        let before = gate.noise
        for _ in 0..<300 { _ = gate.hear(0.03, seconds: 0.1, chirkutSpeaks: true) }
        #expect(gate.noise <= before * 1.01)
        for _ in 0..<300 { _ = gate.hear(0.03, seconds: 0.1) }
        #expect(gate.noise > before * 2)
    }

    /// A closed lid or a broken microphone gives exact zeros, not quiet.
    @Test("Four seconds of exact silence is a silent microphone, once")
    func silentMicrophone() {
        var watch = SilenceWatch(), told: [Bool] = []
        for _ in 0..<41 { told.append(watch.hear(0, seconds: 0.1)) }
        #expect(told.filter { $0 }.count == 1 && told[39])
        told = [watch.hear(0.001, seconds: 0.1)]
        for _ in 0..<40 { told.append(watch.hear(0, seconds: 0.1)) }
        #expect(told.filter { $0 }.count == 1 && told[40])
    }

    /// Bluetooth speakers are not headphones: Chirkut would hear itself and think it was the user.
    @Test("Only named headphones count as headphones", arguments: [("Aman's AirPods Pro", true), ("Galaxy Buds2", true), ("WH-1000XM5", true), ("Beats Studio Pro", true), ("JBL Flip 6", false), ("Living Room Speaker", false), ("Bose QuietComfort Ultra Headphones", true)])
    func headphones(name: String, counts: Bool) { #expect(SoundOutput.isHeadphoneName(name) == counts) }
}
