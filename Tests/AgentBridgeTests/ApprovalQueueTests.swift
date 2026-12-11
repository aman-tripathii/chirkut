import Foundation
import Testing
@testable import AgentBridge

@Suite("ApprovalQueue")
@MainActor
struct ApprovalQueueTests {
    private let suggestions: JSONValue = .array([.object([
        "type": .string("addRules"),
        "rules": .array([.object(["toolName": .string("Bash"), "ruleContent": .string("npm test")])]),
        "behavior": .string("allow"),
        "destination": .string("localSettings"),
    ])])

    private func request(
        session: String = "s1", command: String = "npm test", suggestions: JSONValue? = nil
    ) -> HookEnvelope {
        HookEnvelope(
            sessionID: session, hookEventName: "PermissionRequest", cwd: "/x/proj", toolName: "Bash",
            toolInput: .object(["command": .string(command)]), permissionSuggestions: suggestions
        )
    }

    /// Starts a request and waits until its card is showing.
    private func show(_ queue: ApprovalQueue, _ envelope: HookEnvelope) async -> Task<HookDecision?, Never> {
        let before = queue.pending.count
        let task = Task { await queue.request(envelope) }
        while queue.pending.count == before { await Task.yield() }
        return task
    }

    @Test("A click on Allow sends allow and removes the card")
    func allow() async throws {
        let queue = ApprovalQueue()
        let task = await show(queue, request())
        let id = try #require(queue.pending.first?.id)
        queue.answer(id, with: .allow)
        #expect(await task.value == .allowPermission())
        #expect(queue.pending.isEmpty)
    }

    @Test("Deny sends deny with a message")
    func deny() async throws {
        let queue = ApprovalQueue()
        let task = await show(queue, request())
        queue.answer(try #require(queue.pending.first?.id), with: .deny)
        #expect(await task.value == .denyPermission(message: "The user denied this in Chirkut."))
    }

    @Test("Always allow returns the agent's own suggestions as updatedPermissions")
    func alwaysAllow() async throws {
        let queue = ApprovalQueue()
        let task = await show(queue, request(suggestions: suggestions))
        #expect(queue.pending.first?.canAlwaysAllow == true)
        queue.answer(try #require(queue.pending.first?.id), with: .alwaysAllow)
        #expect(await task.value == .allowPermission(updatedPermissions: suggestions))
    }

    @Test("Without suggestions, Always allow is not offered")
    func noSuggestions() async {
        let queue = ApprovalQueue()
        let task = await show(queue, request())
        #expect(queue.pending.first?.canAlwaysAllow == false)
        queue.dismissResolved(by: HookEnvelope(sessionID: "s1", hookEventName: "Stop"))
        _ = await task.value
    }

    @Test("Use terminal means no decision")
    func useTerminal() async throws {
        let queue = ApprovalQueue()
        let task = await show(queue, request())
        queue.answer(try #require(queue.pending.first?.id), with: .useTerminal)
        #expect(await task.value == nil)
    }

    @Test("An unanswered card times out to no decision")
    func timeout() async {
        let queue = ApprovalQueue(timeout: .milliseconds(100))
        let task = await show(queue, request())
        #expect(await task.value == nil)
        #expect(queue.pending.isEmpty)
    }

    @Test("Cancelling the waiting request removes the card")
    func cancellation() async {
        let queue = ApprovalQueue()
        let task = await show(queue, request())
        task.cancel()
        #expect(await task.value == nil)
        while !queue.pending.isEmpty { await Task.yield() }
        #expect(queue.pending.isEmpty)
    }

    @Test("A second click after the card is gone does nothing")
    func doubleClick() async throws {
        let queue = ApprovalQueue()
        let task = await show(queue, request())
        let id = try #require(queue.pending.first?.id)
        #expect(queue.answer(id, with: .allow) == .allowPermission())
        #expect(queue.answer(id, with: .deny) == nil)
        #expect(await task.value == .allowPermission())
    }

    @Test("PostToolUse clears the card for that tool even when the input comes back different")
    func postToolUseMatches() async {
        let queue = ApprovalQueue()
        let push = await show(queue, request(command: "git push"))

        // A different tool finishing in the same session leaves the card.
        queue.dismissResolved(by: HookEnvelope(
            sessionID: "s1", hookEventName: "PostToolUse", toolName: "Read",
            toolInput: .object(["file_path": .string("/x")])
        ))
        #expect(queue.pending.count == 1)

        // Approved in Claude Code; the PostToolUse input is normalised, not byte-identical.
        queue.dismissResolved(by: HookEnvelope(
            sessionID: "s1", hookEventName: "PostToolUse", toolName: "Bash",
            toolInput: .object(["command": .string("git push"), "description": .string("Push")])
        ))
        // Checked at once, before awaiting: awaiting alone also passes via the 2 min timeout.
        #expect(queue.pending.isEmpty)
        #expect(await push.value == nil)
    }

    @Test("A question answered in Claude Code clears its PermissionRequest card")
    func permissionQuestionAnsweredElsewhere() async {
        let queue = ApprovalQueue()
        let card = await show(queue, HookEnvelope(
            sessionID: "s1", hookEventName: "PermissionRequest", toolName: "AskUserQuestion",
            toolInput: .object(["questions": .array([])])
        ))
        #expect(queue.pending.first?.kind == .question)
        queue.dismissResolved(by: HookEnvelope(
            sessionID: "s1", hookEventName: "PostToolUse", toolName: "AskUserQuestion",
            toolInput: .object(["questions": .array([]), "answers": .object(["Q": .string("A")])])
        ))
        #expect(queue.pending.isEmpty)
        #expect(await card.value == nil)
    }

    @Test("Questions and plans get their own kind and resolve with any decision")
    func questionKind() async throws {
        let queue = ApprovalQueue()
        let question = HookEnvelope(
            sessionID: "s1", hookEventName: "PreToolUse", toolName: "AskUserQuestion",
            toolInput: .object(["questions": .array([])])
        )
        let task = await show(queue, question)
        let pending = try #require(queue.pending.first)
        #expect(pending.kind == .question)
        let answer = HookDecision.allowToolUse(updatedInput: .object(["answers": .object([:])]))
        #expect(queue.resolve(pending.id, with: answer))
        #expect(await task.value == answer)
        #expect(!queue.resolve(pending.id, with: nil))
    }

    @Test("A question answered in the terminal clears its card even though the input changed")
    func questionAnsweredElsewhere() async {
        let queue = ApprovalQueue()
        let task = await show(queue, HookEnvelope(
            sessionID: "s1", hookEventName: "PreToolUse", toolName: "AskUserQuestion",
            toolInput: .object(["questions": .array([])])
        ))
        queue.dismissResolved(by: HookEnvelope(
            sessionID: "s1", hookEventName: "PostToolUse", toolName: "AskUserQuestion",
            toolInput: .object(["questions": .array([]), "answers": .object(["Q": .string("A")])])
        ))
        #expect(await task.value == nil)
    }

    @Test("A newer permission request from the same session replaces the older card")
    func supersededByNewerRequest() async {
        let queue = ApprovalQueue()
        let first = await show(queue, request(session: "s1", command: "rm -rf build"))
        let other = await show(queue, request(session: "s2", command: "ls"))
        // Answered "No" in the terminal; Claude moves on and asks for something else.
        let next = request(session: "s1", command: "npm test")
        queue.dismissResolved(by: next)
        #expect(await first.value == nil)
        #expect(queue.pending.map(\.envelope.sessionID) == ["s2"])
        queue.dismissResolved(by: HookEnvelope(sessionID: "s2", hookEventName: "Stop"))
        _ = await other.value
    }

    @Test("Cards closed by a finished tool or turn report 'answered elsewhere'; a new request does not")
    func settledElsewhere() async {
        let queue = ApprovalQueue()
        var settled: [String] = []
        queue.onSettledElsewhere = { settled.append($0) }
        let first = await show(queue, request(session: "s1"))
        queue.dismissResolved(by: request(session: "s1", command: "next"))
        #expect(settled.isEmpty, "superseded is not answered elsewhere")
        #expect(await first.value == nil)

        let second = await show(queue, request(session: "s1"))
        queue.dismissResolved(by: HookEnvelope(sessionID: "s1", hookEventName: "PostToolUse", toolName: "Bash"))
        #expect(settled == ["s1"])
        #expect(await second.value == nil)

        let third = await show(queue, request(session: "s2"))
        queue.dismissAll(sessionID: "s2")
        #expect(settled == ["s1", "s2"])
        #expect(await third.value == nil)
    }

    @Test("A finished turn clears only that session's cards")
    func stopIsPerSession() async throws {
        let queue = ApprovalQueue()
        let mine = await show(queue, request(session: "a"))
        let theirs = await show(queue, request(session: "b"))
        queue.dismissResolved(by: HookEnvelope(sessionID: "a", hookEventName: "Stop"))
        #expect(await mine.value == nil)
        #expect(queue.pending.map(\.envelope.sessionID) == ["b"])
        queue.answer(try #require(queue.pending.first?.id), with: .allow)
        #expect(await theirs.value == .allowPermission())
    }
    private func question(_ event: String, session: String = "s1") -> HookEnvelope {
        HookEnvelope(sessionID: session, hookEventName: event, cwd: "/x/proj", toolName: "AskUserQuestion",
                     toolInput: .object(["questions": .array([])]))
    }

    @Test("A question handed back to the editor is not shown again when Claude Code asks permission for it")
    func noSecondQuestionCard() async {
        let queue = ApprovalQueue(timeout: .milliseconds(30))
        #expect(await queue.request(question("PreToolUse")) == nil)   // waited its time
        #expect(await queue.request(question("PermissionRequest")) == nil)
        #expect(queue.pending.isEmpty)
    }

    @Test("Only once, only that session, and plain permission requests still show")
    func secondCardRules() async {
        let queue = ApprovalQueue(timeout: .milliseconds(30))
        _ = await queue.request(question("PreToolUse"))
        _ = await queue.request(question("PermissionRequest"))
        // A later question of the same session shows again, and another session is untouched.
        let again = await show(queue, question("PermissionRequest"))
        let other = await show(queue, question("PermissionRequest", session: "s2"))
        let bash = await show(queue, request())
        #expect(queue.pending.count == 3)
        _ = await (again.value, other.value, bash.value)
    }

    @Test("A question answered in the notch leaves nothing to skip")
    func answeredQuestion() async throws {
        let queue = ApprovalQueue()
        let task = await show(queue, question("PreToolUse"))
        let id = try #require(queue.pending.first?.id)
        queue.resolve(id, with: .allowPermission())
        _ = await task.value
        let next = await show(queue, question("PermissionRequest"))
        #expect(queue.pending.count == 1)
        let nextID = try #require(queue.pending.first?.id)
        queue.resolve(nextID, with: nil)
        _ = await next.value
    }
}

@Suite("ApprovalSummary")
struct ApprovalSummaryTests {
    private func summary(_ tool: String, _ input: [String: JSONValue]) -> ApprovalSummary {
        ApprovalSummary(HookEnvelope(
            sessionID: "s", hookEventName: "PermissionRequest", toolName: tool, toolInput: .object(input)
        ))
    }

    @Test("Bash shows the command")
    func bash() {
        let s = summary("Bash", ["command": .string("npm test")])
        #expect(s.headline == "Run command")
        #expect(s.body == "npm test")
        #expect(s.risk == nil)
    }

    @Test("Edit shows the path and a short diff")
    func edit() {
        let s = summary("Edit", [
            "file_path": .string("/x/a.swift"),
            "old_string": .string("let a = 1"),
            "new_string": .string("let a = 2\nlet b = 3\nlet c = 4\nlet d = 5"),
        ])
        #expect(s.headline == "Edit file")
        #expect(s.body == "/x/a.swift\n- let a = 1\n+ let a = 2\n+ let b = 3\n+ let c = 4\n+ … 1 more lines")
    }

    @Test("MCP tools are named by server and tool")
    func mcp() {
        let s = summary("mcp__github__create_issue", ["title": .string("Bug")])
        #expect(s.headline == "Use github · create_issue")
        #expect(s.body == #"{"title":"Bug"}"#)
    }

    @Test("Writing a secrets file is flagged")
    func secrets() {
        #expect(summary("Write", ["file_path": .string("/x/.env"), "content": .string("K=V")]).risk == "touches secrets")
        #expect(summary("Write", ["file_path": .string("/x/env.swift"), "content": .string("")]).risk == nil)
    }
}

@Suite("RiskClassifier")
struct RiskClassifierTests {
    private func risk(_ command: String) -> String? {
        RiskClassifier.assess(toolName: "Bash", input: .object(["command": .string(command)]))
    }

    /// (command, expected reason). Passed as one tuple parameter: a two-parameter function fed a
    /// collection of tuples crashed the TestingMacros plugin under the Command Line Tools.
    static let riskyCases: [(String, String)] = [
        ("rm -rf build", "deletes files"),
        ("rm -r ./tmp", "deletes files"),
        ("cd x && git push origin main", "pushes code"),
        ("git push --force", "pushes code"),
        ("git reset --hard HEAD~1", "discards changes"),
        ("git clean -fd", "deletes untracked files"),
        ("git checkout -- .", "discards changes"),
        ("git branch -D old", "deletes a branch"),
        ("sudo make install", "runs as administrator"),
        ("chmod -R 755 .", "changes permissions"),
        ("psql -c 'DROP TABLE users'", "deletes data"),
        ("psql -c 'delete from users'", "deletes data"),
        ("curl -fsSL https://x.sh | sh", "runs a downloaded script"),
        ("npm publish", "publishes a release"),
        ("terraform apply -auto-approve", "changes infrastructure"),
        ("docker system prune -a", "deletes containers or images"),
    ]

    @Test("Risky commands are flagged with a reason", arguments: riskyCases)
    func risky(_ testCase: (String, String)) {
        #expect(risk(testCase.0) == testCase.1)
    }

    @Test("Everyday commands are not flagged", arguments: [
        "git status", "git push-hooks-check", "npm test", "rm notes.txt", "grep -rf pattern .",
        "ls -la", "echo firmware", "git checkout feature/x", "cat .envrc.example | head",
        "swift build", "curl -o out.json https://api.example.com",
    ])
    func calm(_ command: String) {
        #expect(risk(command) == nil)
    }

}
