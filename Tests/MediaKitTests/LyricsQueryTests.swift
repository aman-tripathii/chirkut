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
