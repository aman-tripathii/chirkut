import Foundation
import Testing
@testable import Assistant

@Suite("Knowing the user's voice")
struct VoiceProfileTests {
    private func print(_ angle: Float) -> [Float] { [cos(angle), sin(angle), 0, 0] }

    @Test("Close to the learned voice is the user, far is someone else, between is unsure")
    func verdicts() {
        let profile = VoiceProfile(prints: [print(0), print(0.1), print(-0.1)])
        #expect(profile.verdict(print(0.2), seconds: 3) == .user)
        #expect(profile.verdict(print(1.4), seconds: 3) == .someoneElse)
        #expect(profile.verdict(print(1.1), seconds: 3) == .unsure)
    }

    @Test("Too little speech, or nothing learned, decides nothing")
    func unsure() {
        #expect(VoiceProfile(prints: [print(0)]).verdict(print(1.5), seconds: 1) == .unsure)
        #expect(VoiceProfile(prints: []).verdict(print(0), seconds: 3) == .unsure)
        #expect(VoiceProfile(prints: [print(0)]).verdict(nil, seconds: 3) == .unsure)
    }

    /// 2026-12-09: with a Hindi hint English came out in Hindi letters; without one, Hindi once
    /// came out in Arabic letters. So no hint first, and the hint only when the script is wrong.
    @Test("Latin and Devanagari are usable; other scripts are not", arguments: [("also I think you have heard", true), ("पुने का मौसम कैसा है आज", true), ("नो बro अभी", true), ("في أيدي سينغا غانا", false), ("", false)])
    func script(text: String, usable: Bool) { #expect(SecondEar.isUsable(text) == usable) }

    /// 2026-12-09: "hey Chiku go left and sit" came back as "ये चिरकुट गो लेफ्ट एंड सिट".
    @Test("English that came back in Hindi letters keeps dictation's words", arguments: [
        ("hey Chiku go left and sit", "ये चिरकुट गो लेफ्ट एंड सिट", true),
        ("Hey Chirkut come out of the notch", "ये चिरकुट कम आउट ऑफ़ दिनोच", true),
        ("Pune ka Mausam Kaisa Hai Aaj", "पुने का मौसम कैसा है आज", false),
        ("no nothing much", "No, nothing much.", false),
    ])
    func dictationKept(dictation: String, second: String, kept: Bool) { #expect(SecondEar.prefersDictation(dictation, over: second) == kept) }

    @Test("Loudness does not change a print")
    func scale() {
        let profile = VoiceProfile(prints: [[3, 4]])
        #expect(abs(profile.score([30, 40]) - 1) < 0.0001)
    }
}

/// Development: CHIRKUT_EAR_LIBS=<folder with transcribe/ and sherpa/>, with the models installed
/// and the Supertonic voice, checks both engines on computer voices.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CHIRKUT_EAR_LIBS"] != nil)) @MainActor
struct SecondEarEngineTests {
    private func say(_ line: String, _ voice: String) async throws -> [Float] {
        let pack = VoicePack.supertonic
        let sound = try await pack.engine.speech(line, voice: voice)
        // To 16 kHz by picking samples: enough for a check.
        let step = pack.rate / 16000
        return stride(from: 0.0, to: Double(sound.count), by: step).map { sound[Int($0)] }
    }

    @Test func recognisesHinglishWithTheName() async throws {
        let text = await SecondEar.shared.transcribe(try await say("Hey Chirkoot, aaj Mumbai mein weather kaisa hai?", "M2"))
        SecondEar.shared.shutdown()
        Swift.print("heard:", text ?? "nil")
        #expect(text != nil)
    }

    @Test func keepsEnglishInEnglishLetters() async throws {
        let text = await SecondEar.shared.transcribe(try await say("Also, I think you have heard of the popular line, winter is coming.", "M2"))
        SecondEar.shared.shutdown()
        Swift.print("english:", text ?? "nil")
        #expect(text?.unicodeScalars.contains { (0x0900...0x097F).contains($0.value) } == false)
    }

    @Test func tellsVoicesApart() async throws {
        var mine: [[Float]] = []
        for line in ["Main aaj office ja raha hoon.", "Yaar, mujhe chai peeni hai.", "Kal subah saat baje utha dena."] {
            mine.append(try #require(await SecondEar.shared.voicePrint(try await say(line, "M1"))))
        }
        let profile = VoiceProfile(prints: mine)
        let same = try #require(await SecondEar.shared.voicePrint(try await say("Battery kitni bachi hai, bata.", "M1")))
        let other = try #require(await SecondEar.shared.voicePrint(try await say("Battery kitni bachi hai, bata.", "M4")))
        SecondEar.shared.shutdown()
        Swift.print("same:", profile.score(same), "other:", profile.score(other))
        #expect(profile.score(same) > profile.score(other) + 0.2)
    }
}
