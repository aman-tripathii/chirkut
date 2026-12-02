import Foundation
import Testing
@testable import AgentBridge

@Suite("Typed Other answers")
struct CustomAnswerTests {
    private let envelope = HookEnvelope(
        sessionID: "s", hookEventName: "PermissionRequest", toolName: "AskUserQuestion",
        toolInput: .object(["questions": .array([
            .object(["question": .string("Which DB?"), "options": .array([.object(["label": .string("Postgres")]), .object(["label": .string("SQLite")])])]),
            .object(["question": .string("Which features?"), "multiSelect": .bool(true),
                     "options": .array([.object(["label": .string("Auth")]), .object(["label": .string("Billing")])])]),
        ])])
    )

    @Test("A typed answer wins for its question; the other question still needs a pick")
    func typed() throws {
        let set = try #require(AgentQuestionSet(envelope))
        #expect(set.answers(for: [[], [1]], custom: [0: "  DuckDB  "]) == ["Which DB?": "DuckDB", "Which features?": "Billing"])
        #expect(set.answers(for: [[], []], custom: [0: "DuckDB"]) == nil)
        #expect(set.answers(for: [[0], []], custom: [1: "Search"]) == ["Which DB?": "Postgres", "Which features?": "Search"])
    }

    @Test("Blank typed text does not count as an answer")
    func blank() throws {
        let set = try #require(AgentQuestionSet(envelope))
        #expect(set.answers(for: [[], [0]], custom: [0: "   "]) == nil)
    }

    @Test("The decision carries the typed answer in updatedInput")
    func decision() throws {
        let set = try #require(AgentQuestionSet(envelope))
        let decision = try #require(set.decision(for: envelope, selections: [[], [0]], custom: [0: "DuckDB"]))
        #expect(decision.output["hookSpecificOutput"]?["decision"]?["updatedInput"]?["answers"]?["Which DB?"] == .string("DuckDB"))
    }
}
