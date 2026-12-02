import Foundation
import Testing
@testable import AgentBridge

/// Plan modes and the full-command check.
@Suite("Approval safety")
struct ApprovalSafetyTests {
    @Test("Approving a plan into a mode sends a session-scoped setMode update")
    func planMode() throws {
        let envelope = HookEnvelope(sessionID: "s", hookEventName: "PermissionRequest", toolName: "ExitPlanMode",
                                    toolInput: .object(["plan": .string("1. Do it")]))
        let review = try #require(PlanReview(envelope))
        let decision = review.approve(envelope, mode: .acceptEdits)
        let update = decision.output["hookSpecificOutput"]?["decision"]?["updatedPermissions"]
        #expect(update == .array([.object([
            "type": .string("setMode"), "mode": .string("acceptEdits"), "destination": .string("session"),
        ])]))
        #expect(review.approve(envelope, mode: .askEachTime).output["hookSpecificOutput"]?["decision"]?["updatedPermissions"]?
            .arrayFirst?["mode"] == .string("default"))
    }

    @Test("Control characters become visible symbols; newlines and tabs stay")
    func controls() {
        let hidden = "echo ok\u{1B}[2K\u{07}\trm -rf ~\u{7F}\nnext"
        #expect(ApprovalSummary.revealControls(hidden) == "echo ok\u{241B}[2K\u{2407}\trm -rf ~\u{2421}\nnext")
    }

    @Test("Long commands need the full view; short ones do not")
    func fullView() {
        func summary(_ command: String) -> ApprovalSummary {
            ApprovalSummary(HookEnvelope(sessionID: "s", hookEventName: "PermissionRequest", toolName: "Bash",
                                         toolInput: .object(["command": .string(command)])))
        }
        #expect(!summary("npm test").needsFullView)
        #expect(!summary(String(repeating: "x", count: 500)).needsFullView, "fits the open island's card")
        #expect(summary(String(repeating: "x", count: 700)).needsFullView)
        #expect(summary((1...12).map { "line \($0)" }.joined(separator: "\n")).needsFullView)
        // A hidden escape sequence is revealed in the body the card shows.
        #expect(summary("ls\u{1B}[8m; rm -rf ~").body.contains("\u{241B}"))
    }
}

private extension JSONValue {
    var arrayFirst: JSONValue? {
        if case .array(let items) = self { return items.first }
        return nil
    }
}
