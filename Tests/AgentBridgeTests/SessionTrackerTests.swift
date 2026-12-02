import Foundation
import Testing
@testable import AgentBridge

@Suite("SessionTracker")
struct SessionTrackerTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func event(
        _ name: String, session: String = "s1", cwd: String? = "/code/chirkut",
        tool: String? = nil, input: JSONValue? = nil, type: String? = nil, message: String? = nil
    ) -> HookEnvelope {
        HookEnvelope(
            sessionID: session, hookEventName: name, cwd: cwd, toolName: tool, toolInput: input,
            message: message, notificationType: type
        )
    }

    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    @Test("The lifecycle seen live: start, prompt, permission, approve, stop, end")
    func lifecycle() {
        var tracker = SessionTracker()
        tracker.apply(event("SessionStart"), at: at(0))
        #expect(tracker.sessions["s1"]?.state == .idle)
        #expect(tracker.sessions["s1"]?.projectName == "chirkut")

        tracker.apply(event("UserPromptSubmit"), at: at(2))
        #expect(tracker.sessions["s1"]?.state == .working)

        tracker.apply(event("PermissionRequest", tool: "Bash",
                            input: .object(["command": .string("git push")])), at: at(6))
        #expect(tracker.sessions["s1"]?.state == .needsApproval("git push"))
        #expect(tracker.sessions["s1"]?.state.needsUser == true)

        // The user approved in the terminal: the tool ran.
        tracker.apply(event("PostToolUse", tool: "Bash"), at: at(9))
        #expect(tracker.sessions["s1"]?.state == .working)

        tracker.apply(event("Stop"), at: at(12))
        #expect(tracker.sessions["s1"]?.state == .done)

        tracker.apply(event("SessionEnd"), at: at(13))
        #expect(tracker.sessions["s1"] == nil)
    }

    @Test("stateSince moves only when the state changes")
    func stateSince() {
        var tracker = SessionTracker()
        tracker.apply(event("UserPromptSubmit"), at: at(0))
        tracker.apply(event("PostToolUse"), at: at(30))
        tracker.apply(event("PostToolUse"), at: at(60))
        #expect(tracker.sessions["s1"]?.stateSince == at(0))
        #expect(tracker.sessions["s1"]?.lastActivity == at(60))
    }

    @Test("Questions and plans need an answer; other PreToolUse calls change nothing")
    func preToolUse() {
        var tracker = SessionTracker()
        tracker.apply(event("UserPromptSubmit"), at: at(0))
        tracker.apply(event("PreToolUse", tool: "Read"), at: at(1))
        #expect(tracker.sessions["s1"]?.state == .working)
        tracker.apply(event("PreToolUse", tool: "AskUserQuestion"), at: at(2))
        #expect(tracker.sessions["s1"]?.state == .needsAnswer)
        tracker.apply(event("PostToolUse", tool: "AskUserQuestion"), at: at(5))
        tracker.apply(event("PreToolUse", tool: "ExitPlanMode"), at: at(6))
        #expect(tracker.sessions["s1"]?.state == .needsAnswer)
    }

    @Test("A permission notification keeps the command from PermissionRequest")
    func permissionNotification() {
        var tracker = SessionTracker()
        tracker.apply(event("PermissionRequest", tool: "Bash",
                            input: .object(["command": .string("rm -rf build")])), at: at(0))
        tracker.apply(event("Notification", type: "permission_prompt",
                            message: "Claude needs your permission to use Bash"), at: at(1))
        #expect(tracker.sessions["s1"]?.state == .needsApproval("rm -rf build"))
    }

    @Test("Notifications map to input requests; idle prompts leave a done session done")
    func notifications() {
        var tracker = SessionTracker()
        tracker.apply(event("Notification", type: "elicitation_dialog", message: "Pick a repo"), at: at(0))
        #expect(tracker.sessions["s1"]?.state == .needsInput("Pick a repo"))

        tracker.apply(event("Stop"), at: at(1))
        tracker.apply(event("Notification", type: "idle_prompt", message: "Claude is waiting"), at: at(61))
        #expect(tracker.sessions["s1"]?.state == .done)

        tracker.apply(event("Notification", type: "permission_prompt"), at: at(70))
        #expect(tracker.sessions["s1"]?.state == .needsApproval(nil))
    }

    @Test("Sessions needing the user come first, then working, idle, done")
    func ordering() {
        var tracker = SessionTracker()
        tracker.apply(event("Stop", session: "done"), at: at(10))
        tracker.apply(event("SessionStart", session: "idle"), at: at(11))
        tracker.apply(event("UserPromptSubmit", session: "old-work"), at: at(1))
        tracker.apply(event("UserPromptSubmit", session: "new-work"), at: at(5))
        tracker.apply(event("PermissionRequest", session: "ask"), at: at(2))
        #expect(tracker.ordered.map(\.id) == ["ask", "new-work", "old-work", "idle", "done"])
    }

    @Test("Done sessions fade after 15 minutes; silent ones after 6 hours")
    func prune() {
        var tracker = SessionTracker()
        tracker.apply(event("Stop", session: "finished"), at: at(0))
        tracker.apply(event("UserPromptSubmit", session: "long-run"), at: at(0))

        tracker.prune(at: at(14 * 60))
        #expect(tracker.sessions.count == 2)

        tracker.prune(at: at(16 * 60))
        #expect(tracker.sessions["finished"] == nil)
        #expect(tracker.sessions["long-run"] != nil)

        tracker.prune(at: at(6 * 60 * 60 + 1))
        #expect(tracker.sessions.isEmpty)
    }

    @Test("A session whose agent process exited is dropped at once; unknown pids wait for the timers")
    func pruneDeadAgent() {
        var tracker = SessionTracker()
        let origin = HookOrigin(chain: [.init(pid: 9, name: "chirkut-hook"), .init(pid: 8, name: "sh"),
                                        .init(pid: 4242, name: "claude")])
        var withOrigin = event("UserPromptSubmit", session: "closed-terminal")
        withOrigin.origin = origin
        tracker.apply(withOrigin, at: at(0))
        tracker.apply(event("UserPromptSubmit", session: "no-origin"), at: at(0))
        #expect(tracker.sessions["closed-terminal"]?.origin?.agentPID == 4242)

        tracker.prune(at: at(1), isAlive: { $0 != 4242 })
        #expect(tracker.sessions["closed-terminal"] == nil)
        #expect(tracker.sessions["no-origin"] != nil)
    }

    @Test("The last prompt labels a session; long or multi-line prompts are shortened")
    func promptLabel() {
        var tracker = SessionTracker()
        let long = String(repeating: "word ", count: 30)
        tracker.apply(HookEnvelope(sessionID: "s1", hookEventName: "UserPromptSubmit", cwd: "/x/p",
                                   prompt: "\n  fix the login redirect\nand then the tests"), at: at(0))
        #expect(tracker.sessions["s1"]?.label == "fix the login redirect")
        tracker.apply(HookEnvelope(sessionID: "s1", hookEventName: "UserPromptSubmit", prompt: long), at: at(1))
        let label = tracker.sessions["s1"]?.label ?? ""
        #expect(label.count == SessionTracker.promptLength)
        #expect(label.hasSuffix("…"))
    }

    @Test("A session title beats the prompt")
    func titleLabel() {
        var tracker = SessionTracker()
        tracker.apply(HookEnvelope(sessionID: "s1", hookEventName: "SessionStart", sessionTitle: "auth refactor"), at: at(0))
        tracker.apply(HookEnvelope(sessionID: "s1", hookEventName: "UserPromptSubmit", prompt: "go"), at: at(1))
        #expect(tracker.sessions["s1"]?.label == "auth refactor")
    }

    @Test("Status-line events update cost and plan windows without changing state")
    func statusLine() {
        var tracker = SessionTracker()
        tracker.apply(event("UserPromptSubmit"), at: at(0))
        let status: JSONValue = .object([
            "session_id": .string("s1"),
            "cost": .object(["total_cost_usd": .number(1.25)]),
            "context_window": .object(["used_percentage": .number(40)]),
            "rate_limits": .object(["five_hour": .object([
                "used_percentage": .number(42), "resets_at": .number(t0.timeIntervalSince1970 + 600),
            ])]),
        ])
        tracker.apply(HookEnvelope(sessionID: "s1", hookEventName: "StatusLine", status: status), at: at(5))
        #expect(tracker.sessions["s1"]?.state == .working)
        #expect(tracker.sessions["s1"]?.stateSince == at(0))
        #expect(tracker.sessions["s1"]?.costUSD == 1.25)
        #expect(tracker.sessions["s1"]?.contextPercent == 40)
        #expect(tracker.fiveHour?.usedPercent == 42)

        // The window disappears once it resets.
        tracker.prune(at: at(601), isAlive: { _ in true })
        #expect(tracker.fiveHour == nil)
    }

    @Test("Sessions are tracked independently")
    func independent() {
        var tracker = SessionTracker()
        tracker.apply(event("UserPromptSubmit", session: "a", cwd: "/x/alpha"), at: at(0))
        tracker.apply(event("PermissionRequest", session: "b", cwd: "/x/beta"), at: at(1))
        tracker.apply(event("SessionEnd", session: "a"), at: at(2))
        #expect(tracker.sessions.keys.sorted() == ["b"])
        #expect(tracker.sessions["b"]?.projectName == "beta")
    }

    @Test("Answering in Chirkut returns a waiting session to working; other states are untouched")
    func approvalAnswered() {
        var tracker = SessionTracker()
        tracker.apply(event("PermissionRequest"), at: at(0))
        tracker.markApprovalAnswered(sessionID: "s1", at: at(5))
        #expect(tracker.sessions["s1"]?.state == .working)
        #expect(tracker.sessions["s1"]?.stateSince == at(5))

        tracker.apply(event("Stop"), at: at(9))
        tracker.markApprovalAnswered(sessionID: "s1", at: at(10))
        #expect(tracker.sessions["s1"]?.state == .done)
        tracker.markApprovalAnswered(sessionID: "missing", at: at(10))
        #expect(tracker.sessions.count == 1)

        tracker.apply(event("PreToolUse", tool: "AskUserQuestion"), at: at(20))
        tracker.markApprovalAnswered(sessionID: "s1", at: at(21))
        #expect(tracker.sessions["s1"]?.state == .working)
    }

    @Test("A later event without cwd keeps the known project")
    func keepsCwd() {
        var tracker = SessionTracker()
        tracker.apply(event("SessionStart", cwd: "/x/alpha"), at: at(0))
        tracker.apply(event("Stop", cwd: nil), at: at(1))
        #expect(tracker.sessions["s1"]?.projectName == "alpha")
    }
}
