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
        // 2026-12-14 and 15: "do" and "to" are English here, not Hindi.
        ("what do you see on my screen", "वट डू यू सी ऑन माई स्क्रीन", true),
        ("scroll to top", "स्क्रोल टू टॉप", true),
        ("open settings yaar", "ओपन सेटिंग्स यार", true),
        ("Ravi Beta Abhi nahin Abhi release ni kara", "अरे अभी बेटा अभी नहीं है अभी मैंने रिलीज नहीं करा है", false),
    ])
    func dictationKept(dictation: String, second: String, kept: Bool) { #expect(SecondEar.prefersDictation(dictation, over: second) == kept) }

    @Test("The chosen recogniser is used when installed; otherwise Qwen3-ASR first, then IndicConformer")
    func recogniserChoice() {
        #expect(SecondEar.choose(nil, installed: [.qwen, .indic]) == .qwen)
        #expect(SecondEar.choose(.indic, installed: [.qwen, .indic]) == .indic)
        #expect(SecondEar.choose(.indic, installed: [.qwen]) == .qwen)
        #expect(SecondEar.choose(.qwen, installed: [.indic]) == .indic)
        #expect(SecondEar.choose(.qwen, installed: []) == nil)
    }

    /// IndicConformer has no English and writes everything in Hindi letters: for an English
    /// sentence the existing guard must keep dictation's words.
    @Test("English in IndicConformer's Hindi letters keeps dictation's words")
    func indicEnglishKept() {
        #expect(SecondEar.prefersDictation("also I think you have heard of it", over: "ऑलसो आई थिंक यू हैव हर्ड ऑफ इट"))
    }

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

/// Development: CHIRKUT_EAR_LIBS set and IndicConformer installed (scripts/make-indic-ear.py)
/// checks it through the bundled sherpa-onnx on computer voices.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CHIRKUT_EAR_LIBS"] != nil
                && SecondEar.installedRecognisers.contains(.indic)), .serialized) @MainActor
struct IndicConformerEngineTests {
    private func say(_ line: String, _ voice: String) async throws -> [Float] {
        let pack = VoicePack.supertonic
        let sound = try await pack.engine.speech(line, voice: voice)
        let step = pack.rate / 16000
        return stride(from: 0.0, to: Double(sound.count), by: step).map { sound[Int($0)] }
    }

    @Test func recognisesHinglishInHindiLetters() async throws {
        let audio = try await say("Hey Chirkoot, aaj Mumbai mein weather kaisa hai?", "M2")
        _ = await SecondEar.shared.transcribe(audio, using: .indic)   // load once, off the clock
        let started = Date()
        let text = await SecondEar.shared.transcribe(audio, using: .indic)
        SecondEar.shared.shutdown()
        Swift.print("indic heard:", text ?? "nil", String(format: "(%.2f s for %.1f s of speech)", Date().timeIntervalSince(started), Double(audio.count) / 16000))
        let heard = try #require(text)
        #expect(heard.unicodeScalars.contains { (0x0900...0x097F).contains($0.value) })
        #expect(heard.contains("मुंबई") || heard.contains("मुम्बई"))
    }

    @Test func englishGoesBackToDictation() async throws {
        let line = "Also, I think you have heard of the popular line, winter is coming."
        let audio = try await say(line, "M2")
        let text = try #require(await SecondEar.shared.transcribe(audio, using: .indic))
        SecondEar.shared.shutdown()
        Swift.print("indic english:", text)
        #expect(SecondEar.prefersDictation(line, over: text))
    }
}
