import Foundation
import Testing
@testable import AgentBridge

/// The step ticker and the last answer, fed by real hook event shapes.
@Suite("Session progress")
struct SessionProgressTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("PostToolUse sets the step; Stop sets the answer; a new prompt clears both")
    func progress() {
        var tracker = SessionTracker()
        tracker.apply(HookEnvelope(sessionID: "s", hookEventName: "UserPromptSubmit", prompt: "fix login"), at: t0)
        tracker.apply(HookEnvelope(sessionID: "s", hookEventName: "PostToolUse", toolName: "Read",
                                   toolInput: .object(["file_path": .string("/x/Login.swift")])), at: t0)
        #expect(tracker.sessions["s"]?.lastStep == "Read Login.swift")

        tracker.apply(HookEnvelope(sessionID: "s", hookEventName: "Stop",
                                   lastAssistantMessage: "Fixed the redirect loop.\nDetails below."), at: t0)
        #expect(tracker.sessions["s"]?.lastAnswer == "Fixed the redirect loop.")

        tracker.apply(HookEnvelope(sessionID: "s", hookEventName: "UserPromptSubmit", prompt: "now tests"), at: t0)
        #expect(tracker.sessions["s"]?.lastStep == nil)
        #expect(tracker.sessions["s"]?.lastAnswer == nil)
    }

    @Test("Steps keep the last eight of the turn and reset on a new prompt")
    func stepHistory() {
        var tracker = SessionTracker()
        for index in 1...10 {
            tracker.apply(HookEnvelope(sessionID: "s", hookEventName: "PostToolUse", toolName: "Read",
                                       toolInput: .object(["file_path": .string("/x/f\(index).swift")])), at: t0)
        }
        #expect(tracker.sessions["s"]?.steps.count == SessionTracker.maxSteps)
        #expect(tracker.sessions["s"]?.steps.last == "Read f10.swift")
        tracker.apply(HookEnvelope(sessionID: "s", hookEventName: "UserPromptSubmit", prompt: "next"), at: t0)
        #expect(tracker.sessions["s"]?.steps.isEmpty == true)
    }

    @Test("A question arriving as a permission request is waiting for an answer, not an approval")
    func questionState() {
        var tracker = SessionTracker()
        tracker.apply(HookEnvelope(sessionID: "s", hookEventName: "PermissionRequest", toolName: "AskUserQuestion"), at: t0)
        #expect(tracker.sessions["s"]?.state == .needsAnswer)
    }

    @Test("Stop's last_assistant_message decodes from the wire")
    func decodes() throws {
        let envelope = try JSONDecoder().decode(HookEnvelope.self, from: Data(
            #"{"session_id":"s","hook_event_name":"Stop","stop_hook_active":false,"last_assistant_message":"Done."}"#.utf8
        ))
        #expect(envelope.lastAssistantMessage == "Done.")
    }
}
