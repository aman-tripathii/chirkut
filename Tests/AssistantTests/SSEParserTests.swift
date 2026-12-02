import Foundation
import Testing
@testable import Assistant

@Suite("SSEParser")
struct SSEParserTests {
    @Test("Event and data lines dispatch on a blank line; comments are ignored")
    func dispatch() {
        var parser = SSEParser()
        #expect(parser.feed(": keep-alive") == nil)
        #expect(parser.feed("event: content_block_delta") == nil)
        #expect(parser.feed("data: {\"a\":1}") == nil)
        #expect(parser.feed("") == SSEParser.Event(name: "content_block_delta", data: "{\"a\":1}"))
        #expect(parser.feed("") == nil)
    }

    @Test("Multi-line data joins with newlines; a trailing event flushes on finish")
    func multiline() {
        var parser = SSEParser()
        _ = parser.feed("data: one")
        _ = parser.feed("data:two")
        #expect(parser.finish() == SSEParser.Event(name: nil, data: "one\ntwo"))
    }
}

