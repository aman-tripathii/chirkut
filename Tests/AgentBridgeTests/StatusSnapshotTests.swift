import Foundation
import Testing
@testable import AgentBridge

/// The status-line JSON shape from code.claude.com/docs/en/statusline and Claude Code v2.1.326.
@Suite("StatusSnapshot")
struct StatusSnapshotTests {
    private let fullJSON = Data(#"""
    {"session_id":"s1","session_name":"auth refactor","model":{"id":"claude-opus","display_name":"Opus"},
     "workspace":{"current_dir":"/x/chirkut","project_dir":"/x/chirkut"},
     "cost":{"total_cost_usd":0.4213,"total_duration_ms":1000},
     "context_window":{"used_percentage":33.6,"remaining_percentage":66.4},
     "rate_limits":{"five_hour":{"used_percentage":42.2,"resets_at":1800000000},
                    "seven_day":{"used_percentage":18,"resets_at":1800300000}}}
    """#.utf8)

    private func snapshot(_ data: Data) throws -> StatusSnapshot {
        StatusSnapshot(try JSONDecoder().decode(JSONValue.self, from: data))
    }

    @Test("Reads model, cost, context and both plan windows")
    func full() throws {
        let s = try snapshot(fullJSON)
        #expect(s.sessionID == "s1")
        #expect(s.modelName == "Opus")
        #expect(s.costUSD == 0.4213)
        #expect(s.contextPercent == 33.6)
        #expect(s.fiveHour == RateWindow(usedPercent: 42.2, resetsAt: Date(timeIntervalSince1970: 1_800_000_000)))
        #expect(s.sevenDay?.usedPercent == 18)
        #expect(s.currentDir == "/x/chirkut")
        #expect(s.sessionName == "auth refactor")
        #expect(s.terminalLine == "Opus · ctx 34% · 5h 42% · 7d 18%")
    }

    @Test("Non-subscribers have no rate limits; the line just omits them")
    func partial() throws {
        let s = try snapshot(Data(#"{"session_id":"s","model":{"display_name":"Sonnet"}}"#.utf8))
        #expect(s.fiveHour == nil)
        #expect(s.terminalLine == "Sonnet")
    }

    @Test("The hook wraps status JSON as a StatusLine event the server can decode")
    func wrapping() throws {
        let event = try #require(HookClient.statusEvent(from: fullJSON))
        let envelope = try JSONDecoder().decode(HookEnvelope.self, from: event)
        #expect(envelope.hookEventName == "StatusLine")
        #expect(envelope.sessionID == "s1")
        #expect(envelope.cwd == "/x/chirkut")
        #expect(envelope.status?["cost"]?["total_cost_usd"] == .number(0.4213))
        #expect(HookClient.statusEvent(from: Data("not json".utf8)) == nil)
        #expect(HookClient.statusEvent(from: Data(#"{"no":"session"}"#.utf8)) == nil)
    }

    @Test("A saved original status line runs with the same input; a slow one is cut off")
    func chain() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ck-sl-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let saved = directory.appendingPathComponent("original.json")

        #expect(StatusLineChain.runOriginal(input: Data("x".utf8), at: saved) == nil)

        try #"{"type":"command","command":"tr a-z A-Z"}"#.write(to: saved, atomically: true, encoding: .utf8)
        let output = StatusLineChain.runOriginal(input: Data("hello".utf8), at: saved)
        #expect(output == Data("HELLO".utf8))

        try #"{"type":"command","command":"sleep 5"}"#.write(to: saved, atomically: true, encoding: .utf8)
        let started = Date()
        #expect(StatusLineChain.runOriginal(input: Data(), at: saved, timeout: 0.3) == nil)
        #expect(Date().timeIntervalSince(started) < 2)
    }
}
