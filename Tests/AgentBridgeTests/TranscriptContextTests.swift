import Foundation
import Testing
@testable import AgentBridge

@Suite("Context from the transcript")
struct TranscriptContextTests {
    private func answer(_ input: Int, _ read: Int, side: Bool = false) -> String {
        #"{"type":"assistant","isSidechain":\#(side),"message":{"usage":{"input_tokens":\#(input),"cache_creation_input_tokens":10,"cache_read_input_tokens":\#(read),"output_tokens":500}}}"#
    }
    private let boundary = #"{"type":"system","subtype":"compact_boundary"}"#

    private func latest(_ lines: [String]) -> TranscriptContext.Finding {
        TranscriptContext.latest(in: Data(lines.joined(separator: "\n").utf8))
    }

    @Test("The newest main answer counts; subagents, empty counts and quoted text do not")
    func newest() {
        let quoted = #"{"type":"user","message":{"content":"the \"usage\" and \"compact_boundary\" words"}}"#
        let failed = #"{"type":"assistant","message":{"usage":{"input_tokens":0,"output_tokens":0}}}"#
        #expect(latest([answer(1, 100), answer(2, 5000), answer(1, 90, side: true), failed, quoted]) == .tokens(5012))
        #expect(latest([quoted]) == .none)
    }

    @Test("After a compaction the old count no longer holds")
    func compacted() {
        #expect(latest([answer(2, 5000), boundary]) == .compacted)
        #expect(latest([answer(2, 5000), boundary, answer(2, 300)]) == .tokens(312))
    }

    @Test("A large tool result after the answer does not hide it")
    func largeTail() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let big = #"{"type":"user","message":{"content":""# + String(repeating: "x", count: 600_000) + #""}}"#
        try Data([answer(2, 5000), big].joined(separator: "\n").utf8).write(to: url)
        #expect(TranscriptContext.tokens(transcript: url.path) == 5012)
        #expect(TranscriptContext.tokens(transcript: "/nope.jsonl") == nil)
    }
}
