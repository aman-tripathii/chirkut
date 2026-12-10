import AVFoundation
import Foundation
import Testing
@testable import Assistant

/// Development: CHIRKUT_ACT=<folder> has the installed Supertonic voice act a few lines, as raw float samples.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CHIRKUT_ACT"] != nil)) @MainActor
struct VoiceActingTests {
    @Test func acts() async throws {
        let pack = VoicePack.supertonic
        for (i, line) in [("क्या बात है! देखा? अपुन को पता था!", false), ("(हँसी) यूज़लेस? अरे भिडू, शोपीस बोल!", false), ("(साँस) क्या हुआ रे? ... रुक, कोई जल्दी नहीं है।", true)].enumerated() {
            for plain in [true, false] {
                var sound: [Float] = []
                if plain { sound = try await pack.engine.speech(Acting.hidden(line.0).replacingOccurrences(of: "...", with: ""), voice: "M1") } else {
                    for phrase in Acting.phrases(line.0, isSerious: line.1) {
                        sound += Acting.performed(try await pack.engine.speech(phrase.text, voice: "M1", feeling: phrase.feeling), rate: pack.rate, pause: phrase.pause, tone: phrase.tone)
                    }
                }
                try sound.withUnsafeBytes { Data($0) }.write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["CHIRKUT_ACT"]!).appendingPathComponent("\(i)-\(plain ? "plain" : "acted")-\(Int(pack.rate)).f32"))
            }
        }
    }

    /// Development: CHIRKUT_LINES_SAID="one|two" with CHIRKUT_LINES_VOICE (default M2) writes each line,
    /// as Supertonic says it, to 0.wav, 1.wav... in CHIRKUT_ACT: a natural voice for spoken trials.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CHIRKUT_LINES_SAID"] != nil)) func says() async throws {
        let env = ProcessInfo.processInfo.environment, pack = VoicePack.supertonic
        for (i, line) in env["CHIRKUT_LINES_SAID"]!.split(separator: "|").enumerated() {
            let sound = try await pack.engine.speech(String(line), voice: env["CHIRKUT_LINES_VOICE"] ?? "M2")
            let format = AVAudioFormat(standardFormatWithSampleRate: pack.rate, channels: 1)!
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sound.count))!
            buffer.frameLength = buffer.frameCapacity
            sound.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: sound.count) }
            let file = try AVAudioFile(forWriting: URL(fileURLWithPath: env["CHIRKUT_ACT"]!).appendingPathComponent("\(i).wav"), settings: format.settings)
            try file.write(from: buffer)
            file.close()
        }
    }
}
