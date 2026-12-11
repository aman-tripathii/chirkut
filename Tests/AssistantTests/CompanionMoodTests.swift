import Foundation
import Testing
@testable import Assistant

/// Settings › Chirkut › Mood: Classic, Bhidu and Chill.
@Suite("Companion mood")
struct CompanionMoodTests {
    @Test("Stored values never change: Classic and Bhidu keep what was saved before the moods")
    func storage() {
        #expect(Personality.chirkut.rawValue == "chirkut" && Personality.og.rawValue == "og" && Personality.chill.rawValue == "chill")
        #expect(Personality.allCases.map(\.mood) == ["Classic", "Bhidu", "Chill"])
        #expect(!Personality.chirkut.isHinglish && Personality.og.isHinglish && Personality.chill.isHinglish)
    }

    @Test("Each mood has its own instructions, examples and jokes; Classic has none to copy")
    func distinct() {
        let who = Personality.allCases.map { $0.companion(isSerious: false, isHindi: false, hasTools: false) }
        #expect(Set(who).count == 3)
        #expect(Personality.chill.companion(isSerious: false, isHindi: false, hasTools: false).hasPrefix(ChillScript.who))
        #expect(Personality.chirkut.examples(isSerious: false).isEmpty && Personality.chirkut.jokes.isEmpty)
        #expect(Personality.chill.examples(isSerious: false).map(\.1) != Personality.og.examples(isSerious: false).map(\.1))
        #expect(Set(Personality.chill.jokes).isDisjoint(with: Personality.og.jokes))
    }

    @Test("Chill is calm Hinglish in Devanagari: no Bambaiya slang, few exclamations")
    func chillVoice() {
        let lines = ChillScript.light.map(\.1) + ChillScript.serious.map(\.1) + ChillScript.jokes
        let devanagari = lines.allSatisfy { $0.unicodeScalars.contains { (0x0900...0x097F).contains($0.value) } }
        #expect(devanagari)
        for slang in ["भिडू", "अपुन", "झकास", "बिंदास"] { #expect(!lines.contains { $0.contains(slang) }, "\(slang)") }
        #expect(lines.joined().filter { $0 == "!" }.count <= 2)
    }

    @Test("Serious talk stays gentle in Chill: help lines, no jokes")
    func chillSerious() {
        let serious = ChillScript.serious.map(\.1).joined()
        #expect(serious.contains("14416") && serious.contains("112"))
        #expect(!serious.contains("(हँसी)"))
    }
}
