import Testing
@testable import MediaKit

/// LRCLIB's two formats: LRC lines, and the word-timed lyricsfile.
@Suite("Lyrics")
struct LyricsTests {
    @Test("LRC lines become timed lines, sorted, each ending where the next starts")
    func lrc() throws {
        let lyrics = try #require(SyncedLyrics.lrc("[ar:Someone]\n[00:30.18]Second\n[00:27.39]First \n[01:02]Third"))
        #expect(lyrics.lines.map(\.text) == ["First", "Second", "Third"])
        #expect(lyrics.lines[0].start == 27.39)
        #expect(lyrics.lines[0].end == 30.18)
        #expect(lyrics.lines[2].start == 62)
        #expect(lyrics.lines[2].end == nil)
    }

    @Test("One LRC line can carry several stamps")
    func repeated() throws {
        let lyrics = try #require(SyncedLyrics.lrc("[00:10.00][00:50.00]Chorus"))
        #expect(lyrics.lines.map(\.start) == [10, 50])
    }

    @Test("Enhanced LRC: the singer tag goes, and each word keeps its own time (LRCLIB, \"Taaron Se\")")
    func enhanced() throws {
        let lyrics = try #require(SyncedLyrics.lrc("""
        [00:13.094]v1: <00:13.094>मेरे <00:13.515>मन <00:13.815>को <00:15.346>
        [00:18.991]v1: <00:18.991>मुझे <00:19.445>छू
        [00:30.000]F: plain line
        """))
        #expect(lyrics.lines.map(\.text) == ["मेरे मन को", "मुझे छू", "plain line"])
        let first = lyrics.lines[0].words
        #expect(first.map(\.text) == ["मेरे ", "मन ", "को"])
        #expect(first.map(\.start) == [13.094, 13.515, 13.815])
        #expect(first.map(\.end) == [13.515, 13.815, 15.346])
        // No closing stamp: the last word ends where the next line starts.
        #expect(lyrics.lines[1].words.last?.end == 30)
        #expect(lyrics.lines[2].words.isEmpty)
        #expect(lyrics.romanized().lines[0].text.contains("<") == false)
        // A copy saved by the old parser, stamps and all, is not used again.
        let old = SyncedLyrics(lines: [.init(text: "v1: <02:59.809>kyum, <03:02.128>kaise", start: 179.8, end: nil, words: [])])
        #expect(LyricsCache.hasRawStamps(old) && !LyricsCache.hasRawStamps(lyrics))
    }

    @Test("The lyricsfile gives each line its words with their own times")
    func lyricsFile() throws {
        let file = """
        version: "1.0"
        metadata:
          title: Blinding Lights
          duration_ms: 200040
        lines:
        - text: "I been tryna call "
          start_ms: 27395
          end_ms: 28960
          words:
          - text: "I "
            start_ms: 27395
            end_ms: 27549
          - text: "been "
            start_ms: 27549
            end_ms: 27740
        - text: "Say \\"hi\\""
          start_ms: 30189
          end_ms: 32529
          words: []
        """
        let lyrics = try #require(SyncedLyrics.lyricsFile(file))
        #expect(lyrics.lines.count == 2)
        #expect(lyrics.lines[0].text == "I been tryna call ")
        #expect(lyrics.lines[0].start == 27.395)
        #expect(lyrics.lines[0].words.map(\.text) == ["I ", "been "])
        #expect(lyrics.lines[0].words[1].end == 27.74)
        #expect(lyrics.lines[1].text == "Say \"hi\"")
        #expect(lyrics.lines[1].words.isEmpty)
    }

    @Test("A record prefers word timing, falls back to LRC, and instrumentals have none")
    func records() {
        let instrumental: [String: Any] = ["instrumental": true, "syncedLyrics": "[00:01.00]x"]
        let lineTimed: [String: Any] = ["syncedLyrics": "[00:01.00]x", "hasWordSync": false]
        let unavailable = LyricsClient.result(from: instrumental) == .unavailable
        let missing = LyricsClient.result(from: nil) == .unavailable
        #expect(unavailable)
        #expect(missing)
        if case .synced(let lyrics) = LyricsClient.result(from: lineTimed) {
            #expect(lyrics.lines.first?.text == "x")
        } else { Issue.record("expected LRC lyrics") }
    }
}
