import Foundation
import Testing
@testable import AgentBridge

/// The payload from code.claude.com/docs/en/hooks.
@Suite("A turn ended by an error")
struct StopFailureTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)
    private func event(_ json: String) throws -> HookEnvelope { try JSONDecoder().decode(HookEnvelope.self, from: Data(json.utf8)) }

    @Test("The session shows the reason, a new prompt clears it, and it leaves like a finished one")
    func lifecycle() throws {
        var tracker = SessionTracker()
        tracker.apply(HookEnvelope(sessionID: "s", hookEventName: "UserPromptSubmit", prompt: "go"), at: start)
        tracker.apply(try event(#"{"session_id":"s","hook_event_name":"StopFailure","error":"rate_limit","error_details":"429 Too Many Requests","last_assistant_message":"API Error: Rate limit reached"}"#), at: start)
        #expect(tracker.sessions["s"]?.state == .failed("Rate or usage limit reached"))
        var later = tracker
        later.prune(at: start + SessionTracker.doneLifetime + 1)
        #expect(later.sessions.isEmpty)
        tracker.apply(HookEnvelope(sessionID: "s", hookEventName: "UserPromptSubmit", prompt: "again"), at: start + 5)
        #expect(tracker.sessions["s"]?.state == .working)
    }

    @Test("An unknown error, or an error object from another agent, still decodes")
    func unknown() throws {
        #expect(SessionTracker.failureReason("something_new") == "Stopped by an error")
        let odd = try event(#"{"session_id":"s","hook_event_name":"Stop","error":{"code":1}}"#)
        #expect(odd.hookEventName == "Stop")
    }
}
