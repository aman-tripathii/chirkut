import Foundation
import Testing
@testable import MediaKit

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
