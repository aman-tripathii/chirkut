import Foundation
import Testing
@testable import AgentBridge

/// Pins the exact output shapes Claude Code v2.1.326 validates (docs/research/claude-code-hooks.md).
@Suite("HookDecision")
struct HookDecisionTests {
    private func json(_ decision: HookDecision) throws -> String {
        String(decoding: try decision.encoded(), as: UTF8.self)
    }

    @Test("Allow is the minimal PermissionRequest decision")
    func allow() throws {
        #expect(try json(.allowPermission()) ==
            #"{"hookSpecificOutput":{"decision":{"behavior":"allow"},"hookEventName":"PermissionRequest"}}"#)
    }

    @Test("Always allow carries updatedPermissions inside the decision")
    func alwaysAllow() throws {
        let rule: JSONValue = .array([.object([
            "type": .string("addRules"),
            "rules": .array([.object(["toolName": .string("Bash"), "ruleContent": .string("npm test")])]),
            "behavior": .string("allow"),
            "destination": .string("localSettings"),
        ])])
        let output = HookDecision.allowPermission(updatedPermissions: rule).output
        #expect(output["hookSpecificOutput"]?["decision"]?["updatedPermissions"] == rule)
        #expect(output["hookSpecificOutput"]?["decision"]?["behavior"] == .string("allow"))
    }

    @Test("Deny carries message, and interrupt only when set")
    func deny() throws {
        #expect(try json(.denyPermission(message: "Not now")) ==
            #"{"hookSpecificOutput":{"decision":{"behavior":"deny","message":"Not now"},"hookEventName":"PermissionRequest"}}"#)
        let interrupting = HookDecision.denyPermission(interrupt: true).output
        #expect(interrupting["hookSpecificOutput"]?["decision"]?["interrupt"] == .bool(true))
    }

    @Test("PreToolUse deny uses permissionDecision and a reason")
    func denyToolUse() throws {
        #expect(try json(.denyToolUse(reason: "Declined in Chirkut")) ==
            #"{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"Declined in Chirkut"}}"#)
    }

    @Test("Answering AskUserQuestion keeps the input and adds the answers map")
    func answering() throws {
        let envelope = HookEnvelope(
            sessionID: "s", hookEventName: "PreToolUse", toolName: "AskUserQuestion",
            toolInput: .object(["questions": .array([.object(["question": .string("Which DB?")])])]),
            toolUseID: "toolu_1"
        )
        let decision = try #require(HookDecision.answering(envelope, with: ["Which DB?": "Postgres"]))
        let input = decision.output["hookSpecificOutput"]?["updatedInput"]
        #expect(input?["answers"] == .object(["Which DB?": .string("Postgres")]))
        #expect(input?["questions"] == envelope.toolInput?["questions"])
        #expect(decision.output["hookSpecificOutput"]?["permissionDecision"] == .string("allow"))
    }

    @Test("Answering refuses anything that is not AskUserQuestion")
    func answeringWrongTool() {
        let bash = HookEnvelope(
            sessionID: "s", hookEventName: "PreToolUse", toolName: "Bash",
            toolInput: .object(["command": .string("ls")])
        )
        #expect(HookDecision.answering(bash, with: ["x": "y"]) == nil)
    }
}
