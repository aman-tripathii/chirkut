import CoreGraphics
import Foundation
import Testing
@testable import Assistant

@Suite("Typing Unicode text")
@MainActor
struct TypingTests {
    @Test("Chunks stay within 20 UTF-16 units and never split a character")
    func chunks() {
        let hindi = "नमस्ते दुनिया, आज मौसम अच्छा है"
        let emoji = String(repeating: "👋🏽", count: 9)   // 4 units each
        for text in [hindi, emoji, String(repeating: "a", count: 45), "ok 👨‍👩‍👧 fine"] {
            let pieces = Typing.chunks(text)
            #expect(pieces.joined() == text)
            #expect(pieces.allSatisfy { $0.utf16.count <= 20 || $0.count == 1 })
        }
        #expect(Typing.chunks(emoji).map(\.utf16.count) == [20, 16])
        #expect(Typing.chunks("").isEmpty)
    }

    @Test("Text becomes tagged key events carrying the characters")
    func events() throws {
        let text = "नमस्ते 👋🏽"
        let events = try TaggedEventPoster().events(for: .text(text))
        #expect(events.count == Typing.chunks(text).count * 2 && events.allSatisfy(TaggedEventPoster.isChirkut))
        var carried = ""
        for event in events where event.type == .keyDown {
            var length = 0
            var units = [UniChar](repeating: 0, count: 32)
            event.keyboardGetUnicodeString(maxStringLength: 32, actualStringLength: &length, unicodeString: &units)
            carried += String(utf16CodeUnits: units, count: length)
        }
        #expect(carried == text)
    }
}
