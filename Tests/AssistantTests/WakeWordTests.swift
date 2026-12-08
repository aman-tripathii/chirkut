import AVFoundation
import Foundation
import Testing
@testable import Assistant

@Suite("Hey Chirkut")
struct WakeWordTests {
    @Test("The ways Apple's dictation hears it wake it, with the order that follows", arguments: [
        ("Hey Chirkut go sit on the left", "go sit on the left"), ("he Chiraku go sit on the left", "go sit on the left"), ("Hey Chiku what's the weather today", "what's the weather today"),
        ("Hey Chaka come here", "come here"), ("Play Chirkoot scroll down", "scroll down"), ("tell everyone hey Chira Kuta, dance", "dance"), ("हे चिरकुट इधर आओ", "इधर आओ"), ("Hey Chirkut", ""), ("Ei Chokka come Here", "come here"), ("Hey Chilcoot come here", "come here"),
    ])
    func wakes(heard: String, order: String) { #expect(WakeMatcher().command(in: heard) == order) }

    @Test("Ordinary talk does not", arguments: ["hey Jack can you come here", "hey check this out", "hey Chuck", "he checked the list", "I like chicken", "hey Charlie", "play Coldplay", "the cheque is here", "hey Siri what's the weather", "Chirkut is an app"])
    func sleeps(heard: String) { #expect(WakeMatcher().command(in: heard) == nil) }

    @Test("It learns what it hears from you, but nothing too ordinary")
    func learns() {
        #expect(WakeMatcher.teachable("Hey, chocolate.") == "hey chocolate")
        #expect(WakeMatcher.teachable("hey") == nil && WakeMatcher.teachable("Hey Siri") == nil && WakeMatcher.teachable("hey can you come over here") == nil)
        let matcher = WakeMatcher(learned: ["hey chocolate"])
        #expect(matcher.command(in: "Hey, chocolate. Go home") == "go home" && matcher.command(in: "hey chocolates") == nil)
        #expect(matcher.command(in: "He chocolate come here") == "come here" && matcher.command(in: "I like chocolate") == nil)
    }

    @Test("A misheard name still leaves the order to check")
    func guesses() {
        #expect(WakeMatcher.guesses(in: "he Akka go sit on the left").contains("go sit on the left"))
        #expect(WakeMatcher.guesses(in: "please go sit on the left").isEmpty && WakeMatcher.guesses(in: "hey Jaha").isEmpty)
    }

    @Test("Its own answer coming back through the microphone is no question")
    func echo() {
        #expect(WakeMatcher.isEcho("music stopped", of: "Music stopped."))
        #expect(WakeMatcher.isEcho("music stop", of: "Music stopped."))
        #expect(WakeMatcher.isEcho("it is sunny and 31 degrees", of: "It is sunny and 31 degrees in Pune. Rain is likely tomorrow."))
        #expect(!WakeMatcher.isEcho("and what is the capital of Japan", of: "The capital of France is Paris, and it is lovely."))
        #expect(WakeMatcher.isHalf("open the") && !WakeMatcher.isHalf("open the weather"))
        #expect(!WakeMatcher.isEcho("and what about tomorrow", of: "It is sunny and 31 degrees in Pune."))
        #expect(!WakeMatcher.isEcho("open YouTube", of: "") && !WakeMatcher.isEcho("", of: "Hello"))
    }

    @Test("Its own Hindi answer, written by the recogniser in Latin letters, is no question either")
    func hindiEcho() {
        let story = "एक था जंगल, जिसमें एक छोटा सा खरगोश रहता था। एक दिन उसे एक जादुई गाजर मिली, जिसने उसका जीवन बदल दिया।"
        #expect(WakeMatcher.isEcho("ek Tha Jungle Chhota Tha ek Din Use ek Jaadu Gali jisne uska Jeevan Badal Diya", of: story))
        for question in ["aur ek", "aur ek kahani sunao", "phir kya hua", "what is the time", "khargosh ka naam kya tha"] { #expect(!WakeMatcher.isEcho(question, of: story), "\(question)") }
    }

    @Test("A sentence that stops on a joining word is not finished", arguments: ["scroll up to the", "open my", "remind me to call mom and", "mujhe batao ki"])
    func unfinished(heard: String) { #expect(WakeMatcher.isUnfinished(heard)) }

    @Test("A finished one is", arguments: ["scroll up", "what is that for", "turn it on", "who is it from", "stop", "to", "tell me more about it"])
    func finished(heard: String) { #expect(!WakeMatcher.isUnfinished(heard)) }

    @Test("The gate opens for a voice, pauses after it, and stays shut in a quiet or steadily noisy room")
    func gate() {
        var gate = SpeechGate()
        func hear(_ level: Float, _ chunks: Int) -> Int { (0..<chunks).reduce(0) { n, _ in n + (gate.hear(level, seconds: 0.1) == .pause ? 1 : 0) } }
        #expect(hear(0.001, 100) == 0 && !gate.isOpen)
        #expect(hear(0.05, 10) == 0 && gate.isOpen)
        #expect(hear(0.001, 30) == 1 && !gate.isOpen)
        #expect(hear(0.05, 450) >= 2)
        _ = hear(0.012, 600)
        #expect(!gate.isOpen)
    }

    /// Development: CHIRKUT_WAKE=<audio file> plays it in real time into the real recogniser and prints what wakes it.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CHIRKUT_WAKE"] != nil)) @MainActor
    func recording() async throws {
        let listener = WakeListener(), file = try AVAudioFile(forReading: URL(fileURLWithPath: ProcessInfo.processInfo.environment["CHIRKUT_WAKE"]!))
        var log: [String] = []
        listener.onEvent = { if case .pause(let said) = $0 { log.append("said: \(said) | order: \(WakeMatcher().command(in: said) ?? "-")") } }
        let ear = try await listener.listen(), size = AVAudioFrameCount(file.processingFormat.sampleRate * 0.1)
        while file.framePosition < file.length, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: size) {
            try file.read(into: buffer, frameCount: size)
            ear.hear(buffer)
            try await Task.sleep(for: .milliseconds(100))
        }
        try await Task.sleep(for: .seconds(1))
        listener.stop()
        try log.joined(separator: "\n").write(toFile: ProcessInfo.processInfo.environment["CHIRKUT_WAKE"]! + ".txt", atomically: true, encoding: .utf8)
    }
}
