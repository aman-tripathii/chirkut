import Foundation
import Testing
@testable import AgentBridge

@Suite("AgentQuestionSet")
struct AgentQuestionSetTests {
    /// The input shape Claude Code v2.1.326 validates.
    private func ask(_ questions: [JSONValue]) -> HookEnvelope {
        HookEnvelope(
            sessionID: "s", hookEventName: "PreToolUse", toolName: "AskUserQuestion",
            toolInput: .object(["questions": .array(questions)]), toolUseID: "toolu_1"
        )
    }

    private func question(_ text: String, _ labels: [String], multi: Bool = false) -> JSONValue {
        .object([
            "question": .string(text),
            "header": .string("H"),
            "options": .array(labels.map { .object(["label": .string($0), "description": .string("about \($0)")]) }),
            "multiSelect": .bool(multi),
        ])
    }

    @Test("Parses questions, options, descriptions and multi-select")
    func parses() throws {
        let set = try #require(AgentQuestionSet(ask([
            question("Which DB?", ["Postgres", "SQLite"]),
            question("Which features?", ["Auth", "Billing", "Search"], multi: true),
        ])))
        #expect(set.questions.count == 2)
        #expect(set.questions[0].options.map(\.label) == ["Postgres", "SQLite"])
        #expect(set.questions[0].options[0].detail == "about Postgres")
        #expect(set.questions[1].allowsMultiple)
        #expect(!set.answersOnFirstClick)
    }

    @Test("One single-choice question answers on the first click")
    func firstClick() throws {
        let single = try #require(AgentQuestionSet(ask([question("Q?", ["A", "B"])])))
        let multi = try #require(AgentQuestionSet(ask([question("Q?", ["A", "B"], multi: true)])))
        #expect(single.answersOnFirstClick)
        #expect(!multi.answersOnFirstClick)
    }

    @Test("Answers map question text to label; multi-select joins with a comma")
    func answers() throws {
        let set = try #require(AgentQuestionSet(ask([
            question("Which DB?", ["Postgres", "SQLite"]),
            question("Which features?", ["Auth", "Billing", "Search"], multi: true),
        ])))
        #expect(set.answers(for: [[1], [2, 0]]) == ["Which DB?": "SQLite", "Which features?": "Auth, Search"])
    }

    /// Explicitly typed: an inline nested-array literal in `arguments:` crashed the TestingMacros
    /// plugin under the Command Line Tools (CLAUDE.md).
    static let invalidSelections: [[[Int]]] = [
        [], [[0]], [[0], []], [[0, 1], [0]], [[5], [0]],
    ]

    @Test("Incomplete or invalid selections produce no answer", arguments: invalidSelections)
    func invalid(_ selections: [[Int]]) throws {
        let set = try #require(AgentQuestionSet(ask([
            question("Which DB?", ["Postgres", "SQLite"]),
            question("Which features?", ["Auth", "Billing"], multi: true),
        ])))
        #expect(set.answers(for: selections) == nil)
    }

    @Test("The decision keeps the questions and adds the answers")
    func decision() throws {
        let envelope = ask([question("Which DB?", ["Postgres", "SQLite"])])
        let set = try #require(AgentQuestionSet(envelope))
        let decision = try #require(set.decision(for: envelope, selections: [[0]]))
        let input = decision.output["hookSpecificOutput"]?["updatedInput"]
        #expect(input?["answers"] == .object(["Which DB?": .string("Postgres")]))
        #expect(input?["questions"] == envelope.toolInput?["questions"])
    }

    @Test("Other tools and malformed input are not questions")
    func notQuestions() {
        #expect(AgentQuestionSet(HookEnvelope(sessionID: "s", hookEventName: "PreToolUse", toolName: "Bash")) == nil)
        #expect(AgentQuestionSet(ask([])) == nil)
        #expect(AgentQuestionSet(ask([.object(["question": .string("no options")])])) == nil)
    }
}

@Suite("Questions carried by a PermissionRequest")
struct PermissionQuestionTests {
    /// Seen live in VS Code: Claude Code asks permission to use AskUserQuestion.
    private let envelope = HookEnvelope(
        sessionID: "s", hookEventName: "PermissionRequest", toolName: "AskUserQuestion",
        toolInput: .object(["questions": .array([.object([
            "question": .string("No project yet?"), "header": .string("No project"), "multiSelect": .bool(false),
            "options": .array([.object(["label": .string("Create it")]), .object(["label": .string("Skip")])]),
        ])])])
    )

    @Test("Answers go back as a PermissionRequest allow with the answers in updatedInput")
    func answer() throws {
        let set = try #require(AgentQuestionSet(envelope))
        let decision = try #require(set.decision(for: envelope, selections: [[0]]))
        let output = decision.output["hookSpecificOutput"]
        #expect(output?["hookEventName"] == .string("PermissionRequest"))
        #expect(output?["decision"]?["behavior"] == .string("allow"))
        #expect(output?["decision"]?["updatedInput"]?["answers"] == .object(["No project yet?": .string("Create it")]))
    }

    @Test("Plans carried by a PermissionRequest allow or deny in that shape")
    func plan() throws {
        let planEnvelope = HookEnvelope(sessionID: "s", hookEventName: "PermissionRequest", toolName: "ExitPlanMode",
                                        toolInput: .object(["plan": .string("1. Do it")]))
        let review = try #require(PlanReview(planEnvelope))
        #expect(review.approve(planEnvelope) == .allowPermission())
        #expect(review.keepPlanning(planEnvelope) == .denyPermission(message: PlanReview.keepPlanningReason))
    }
}

@Suite("PlanReview")
struct PlanReviewTests {
    private let envelope = HookEnvelope(
        sessionID: "s", hookEventName: "PreToolUse", toolName: "ExitPlanMode",
        toolInput: .object(["plan": .string("1. Add the table\n2. Write the migration")])
    )

    @Test("Reads the plan; approving allows with the input unchanged")
    func approve() throws {
        let review = try #require(PlanReview(envelope))
        #expect(review.plan.hasPrefix("1. Add the table"))
        #expect(review.approve(envelope) == .allowToolUse(updatedInput: envelope.toolInput!))
    }

    @Test("Keep planning denies with a reason Claude reads")
    func keepPlanning() throws {
        let decision = try #require(PlanReview(envelope)).keepPlanning(envelope)
        #expect(decision.output["hookSpecificOutput"]?["permissionDecision"] == .string("deny"))
        #expect(decision.output["hookSpecificOutput"]?["permissionDecisionReason"]?.stringValue?.contains("keep planning") == true)
    }
}
