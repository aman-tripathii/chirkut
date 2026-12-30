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
        // The loudest reading of the whole clip: a busy Mac may start the sound late.
        var during: Float = 0
        while !ended { during = max(during, VoiceMeter.level); try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(300))
        let after = VoiceMeter.level
        player.stop()
        #expect(during > 0.01)
        #expect(after == 0)
    }
}
