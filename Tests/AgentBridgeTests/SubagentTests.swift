import Foundation
import Testing
@testable import AgentBridge

/// Payloads from code.claude.com/docs/en/hooks.
@Suite("Subagents")
struct SubagentTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)
    private func event(_ name: String, agent: String? = nil, type: String? = nil, command: String? = nil) -> HookEnvelope {
        HookEnvelope(sessionID: "s", hookEventName: name, toolName: command == nil ? nil : "Bash",
                     toolInput: command.map { .object(["command": .string($0)]) }, subagentID: agent, subagentType: type)
    }

    @Test("A helper shows its own steps, which stay out of the session's list, until it stops")
    func lifecycle() throws {
        var tracker = SessionTracker()
        tracker.apply(event("UserPromptSubmit"), at: start)
        let json = #"{"session_id":"s","hook_event_name":"SubagentStart","agent_id":"a1","agent_type":"Explore"}"#
        tracker.apply(try JSONDecoder().decode(HookEnvelope.self, from: Data(json.utf8)), at: start)
        tracker.apply(event("SubagentStart", agent: "a2", type: "Plan"), at: start)
        tracker.apply(event("PostToolUse", agent: "a1", type: "Explore", command: "ls"), at: start + 1)
        tracker.apply(event("PostToolUse", command: "pwd"), at: start + 2)
        let session = try #require(tracker.sessions["s"])
        #expect(session.subagents.map(\.type) == ["Explore", "Plan"])
        #expect(session.subagents[0].lastStep == "Ran ls" && session.subagents[1].lastStep == nil)
        #expect(session.steps == ["Ran pwd"])
        tracker.apply(event("SubagentStop", agent: "a1", type: "Explore"), at: start + 3)
        #expect(tracker.sessions["s"]?.subagents.map(\.id) == ["a2"])
        #expect(tracker.sessions["s"]?.state == .working)
    }

    @Test("A helper finishing after the session is done does not make it look busy; a silent one is dropped")
    func ends() {
        var tracker = SessionTracker()
        tracker.apply(event("SubagentStart", agent: "a1", type: "Explore"), at: start)
        tracker.apply(event("Stop"), at: start + 1)
        tracker.apply(event("SubagentStop", agent: "", type: ""), at: start + 2)
        #expect(tracker.sessions["s"]?.state == .done)
        tracker.prune(at: start + SessionTracker.subagentSilence + 1)
        #expect(tracker.sessions["s"]?.subagents.isEmpty == true)
    }
}
