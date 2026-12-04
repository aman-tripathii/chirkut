import Foundation
import Testing
@testable import MediaKit

@Suite("Lyrics query")
struct LyricsQueryTests {
    @Test("Artist - Song (Official Video) from a browser")
    func dashed() {
        let terms = LyricsQuery.terms(title: "Arijit Singh - Kesariya (Official Video) [4K]", artist: "Sony Music India", fromVideo: true)
        #expect(terms.title == "Kesariya")
        #expect(terms.artist == "Arijit Singh")
    }

    @Test("Song | Film | Singer keeps the first part and the channel")
    func barred() {
        let terms = LyricsQuery.terms(title: "Tum Hi Ho | Aashiqui 2 | Arijit Singh", artist: "T-Series", fromVideo: true)
        #expect(terms.title == "Tum Hi Ho")
        #expect(terms.artist == "T-Series")
    }

    @Test("YouTube's Topic channels and VEVO lose the suffix")
    func channels() {
        #expect(LyricsQuery.terms(title: "Shape of You", artist: "Ed Sheeran - Topic", fromVideo: true).artist == "Ed Sheeran")
        #expect(LyricsQuery.terms(title: "Hello", artist: "AdeleVEVO", fromVideo: true).artist == "Adele")
    }

    @Test("Player titles keep their dashes")
    func player() {
        let terms = LyricsQuery.terms(title: "Song - Live", artist: "Band", fromVideo: false)
        #expect(terms.title == "Song - Live")
        #expect(terms.artist == "Band")
        #expect(!terms.fromVideo)
    }

    @Test("A title-only search accepts only a close length")
    func closest() {
        let far: [String: Any] = ["syncedLyrics": "[00:01.00]a", "duration": 400.0]
        let near: [String: Any] = ["syncedLyrics": "[00:01.00]b", "duration": 262.0]
        let plain: [String: Any] = ["syncedLyrics": "", "duration": 268.0]
        let records = [far, plain, near]
        let picked = LyricsQuery.closest(records, duration: 268)
        #expect(picked?["syncedLyrics"] as? String == "[00:01.00]b")
        let none = LyricsQuery.closest([far], duration: 268)
        #expect(none == nil)
    }
}

@Suite("Latin lyrics preference")
struct LatinPreferenceTests {
    @Test("Latin share ignores timestamps and punctuation")
    func share() {
        #expect(LyricsQuery.latinShare("[00:13.75] Tum hi ho") == 1)
        #expect(LyricsQuery.latinShare("[00:13.75] سجدے کیے") == 0)
        #expect(LyricsQuery.latinShare("") == 0)
    }

    @Test("Picks a Latin version of about the same length")
    func pick() {
        let urdu: [String: Any] = ["syncedLyrics": "[00:01.00] سجدے کیے", "duration": 460.0]
        let latinLong: [String: Any] = ["syncedLyrics": "[00:01.00] sajde kiye", "duration": 520.0]
        let latin: [String: Any] = ["syncedLyrics": "[00:01.00] sajde kiye", "duration": 455.0]
        let records = [urdu, latinLong, latin]
        let picked = LyricsQuery.latinVersion(records, duration: 461)
        #expect((picked?["duration"] as? Double) == 455)
        let onlyUrdu = [urdu]
        #expect(LyricsQuery.latinVersion(onlyUrdu, duration: 461) == nil)
    }
}
