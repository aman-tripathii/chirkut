import Testing
@testable import MediaKit

@Suite("Romanized lyrics")
struct RomanizeTests {
    @Test("Devanagari becomes plain Latin letters")
    func devanagari() {
        #expect(SyncedLyrics.romanize("जिंदगी जीनी") == "jindagi jini")
        #expect(SyncedLyrics.romanize("रहिए") == "rahie")
    }

    @Test("Latin and accented Latin lines stay as they are")
    func latin() {
        #expect(SyncedLyrics.romanize("Death wish") == "Death wish")
        #expect(SyncedLyrics.romanize("Café del Mar") == "Café del Mar")
    }

    @Test("Mixed lines keep the English and convert the rest")
    func mixed() {
        #expect(SyncedLyrics.romanize("Death wish है") == "Death wish hai")
    }

    @Test("Words and timings survive")
    func words() {
        let line = SyncedLyrics.Line(text: "दूर", start: 1, end: 2, words: [.init(text: "दूर", start: 1, end: 2)])
        let out = SyncedLyrics(lines: [line]).romanized()
        #expect(out.lines.first?.text == "dura")
        #expect(out.lines.first?.words.first?.text == "dura")
        #expect(out.lines.first?.start == 1)
    }
}
