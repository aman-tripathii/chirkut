import Foundation
import Testing
@testable import Assistant

/// 2026-12-09: the mouth kept moving after the voice ended. The meter follows what is played.
@Suite("The voice's loudness, for the mouth") @MainActor
struct VoiceMeterTests {
    @Test("It reads the sound while it plays and falls to nothing when it stops")
    func followsPlayback() async throws {
        let player = SpeechPlayer(), rate = 24000.0
        let tone = (0..<Int(rate)).map { Float(0.03 * sin(Double($0) * 0.3)) }
        var ended = false
        try player.play(tone, rate: rate, semitones: 0) { ended = true }
        // The loudest reading of the whole clip, taken away from the main thread: the other tests share that,
        // and on a busy Mac this one may not get a turn until the clip is over.
        let reading = Task.detached {
            var peak: Float = 0, count = 0
            while !Task.isCancelled { peak = max(peak, VoiceMeter.level); count += 1; try? await Task.sleep(for: .milliseconds(20)) }
            return (peak: peak, count: count)
        }
        while !ended { try await Task.sleep(for: .milliseconds(50)) }
        reading.cancel()
        let during = await reading.value
        try await Task.sleep(for: .milliseconds(300))
        let after = VoiceMeter.level
        player.stop()
        #expect(during.peak > 0.01, "\(during.count) readings")
        #expect(after == 0)
    }
}
