import Foundation
import Testing
@testable import AgentBridge

/// Codex v0.169 rejects a PermissionRequest reply that carries updatedInput, updatedPermissions
/// or interrupt (codex-rs/hooks output_parser.rs). Every Codex reply must be a bare allow or deny.
@Suite("Codex decisions")
@MainActor
struct CodexDecisionTests {
    private let rules: JSONValue = .array([.object(["type": .string("addRules")])])

    private func codexRequest() -> HookEnvelope {
        HookEnvelope(sessionID: "c1", hookEventName: "PermissionRequest", cwd: "/x/proj", toolName: "Bash",
                     toolInput: .object(["command": .string("rm -rf build")]), agentName: "codex")
    }

    @Test("Allow loses its rewrites; deny loses interrupt and gains a message")
    func reshaped() {
        #expect(HookDecision.allowPermission(updatedInput: .object([:]), updatedPermissions: rules)
            .compatible(with: .codex) == .allowPermission())
        #expect(HookDecision.denyPermission(message: nil, interrupt: true)
            .compatible(with: .codex) == .denyPermission(message: "Denied from Chirkut"))
        #expect(HookDecision.allowToolUse(updatedInput: .object([:])).compatible(with: .codex) == nil)
        #expect(HookDecision.denyToolUse(reason: "no").compatible(with: .codex) == nil)
    }

    @Test("Claude Code decisions pass through unchanged")
    func claudeUnchanged() {
        let always = HookDecision.allowPermission(updatedPermissions: rules)
        #expect(always.compatible(with: .claude) == always)
    }

    @Test("The bytes sent to Codex carry only behavior")
    func wire() throws {
        let bytes = try #require(HookDecision.allowPermission(updatedPermissions: rules).compatible(with: .codex)).encoded()
        let text = String(decoding: bytes, as: UTF8.self)
        #expect(text == #"{"hookSpecificOutput":{"decision":{"behavior":"allow"},"hookEventName":"PermissionRequest"}}"#)
    }

    @Test("The queue reshapes a Codex answer whatever the caller built")
    func queueChokePoint() async throws {
        let queue = ApprovalQueue()
        let task = Task { await queue.request(codexRequest()) }
        while queue.pending.isEmpty { await Task.yield() }
        let id = try #require(queue.pending.first?.id)
        queue.resolve(id, with: .allowPermission(updatedPermissions: rules))
        #expect(await task.value == .allowPermission())
    }

    @Test("chirkut-hook --agent codex tags the event; anything else passes untouched")
    func tagging() throws {
        let raw = Data(#"{"session_id":"c1","hook_event_name":"Stop","last_assistant_message":"Done."}"#.utf8)
        let envelope = try JSONDecoder().decode(HookEnvelope.self, from: HookClient.tagged(raw, agent: "codex"))
        #expect(envelope.agent == .codex)
        #expect(try JSONDecoder().decode(HookEnvelope.self, from: HookClient.tagged(raw, agent: nil)).agent == .claude)
        let junk = Data("not json".utf8)
        #expect(HookClient.tagged(junk, agent: "codex") == junk)
        let unknown = HookEnvelope(sessionID: "s", hookEventName: "Stop", agentName: "somethingelse")
        #expect(unknown.agent == .claude)
    }
}
