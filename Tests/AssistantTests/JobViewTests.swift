import Foundation
import Testing
@testable import Assistant

/// A reading as big as a real snapshot, the same every time.
@MainActor
final class BigReadTool: AgentTool {
    let spec = ToolSpec(name: "ui_snapshot", description: "Look", parameters: [ToolParameter("n", .integer, "Which", required: false)])
    func run(_ arguments: [String: Any]) async throws -> String {
        String(repeating: "Suite Desk row with some text in it\n", count: 40)
    }
}

@MainActor
final class FailingTool: AgentTool {
    let spec = ToolSpec(name: "ui_type", description: "Type", parameters: [ToolParameter("text", .string, "Text")], effect: .action)
    func run(_ arguments: [String: Any]) async throws -> String { throw JobToolFailure("No text field is focused.\nTry clicking one first.") }
}

struct JobToolFailure: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}

@Suite("Short context for long jobs")
@MainActor
struct JobViewTests {
    static let goal = GoalContract(outcome: "File the forty invoices", verification: ["All 40 are filed", "The total is saved"])

    func tools() -> [AgentTool] { [BigReadTool(), JobPressTool(World())] }

    func makeRunner(_ backend: AgentBackend) -> AgentRunner {
        let runner = AgentRunner(backend: backend, tools: tools())
        runner.approve = { _, _ in true }
        return runner
    }

    func journal() throws -> JobJournal {
        try JobJournal.start(Self.goal, at: FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-jobs-\(UUID().uuidString)/job.jsonl"))
    }

    func reads(_ count: Int, text: (Int) -> String = { _ in "" }) -> [AgentTurn] {
        // Look, act, look, act: what a real chain does (looking forty times in a row is refused as a loop).
        (0..<count).map { step in
            let call = step.isMultiple(of: 2)
                ? ToolCall(id: "c\(step)", name: "ui_snapshot", arguments: #"{"n":\#(step)}"#)
                : ToolCall(id: "c\(step)", name: "ui_click", arguments: #"{"label":"Next","ref":"s\#(step)aa:e\#(step)"}"#)
            return AgentTurn(text: text(step), calls: [call], rawAnthropic: nil, stopReason: "tool_use")
        }
            + [AgentTurn(text: "Filed.", calls: [], rawAnthropic: nil, stopReason: "end_turn")]
    }

    @Test("Step 40 costs what step 10 did; without a job the same chain keeps growing")
    func flat() async throws {
        let backend = ScriptedBackend(reads(41))
        let runner = makeRunner(backend)
        runner.journal = try journal()
        _ = try await runner.send(Self.goal.prompt, system: "s") { _ in }
        let sizes = runner.stepSizes
        #expect(sizes.count == 42)
        let growth = Double(sizes[40] - sizes[10]) / Double(sizes[10])
        #expect(abs(growth) < 0.05, "step 10: \(sizes[10]), step 40: \(sizes[40])")

        let plain = makeRunner(ScriptedBackend(reads(41)))
        _ = try await plain.send(Self.goal.prompt, system: "s") { _ in }
        #expect(plain.stepSizes[20] > plain.stepSizes[10] * 3 / 2, "the plain loop grows, which is what the job view fixes")
    }

    @Test("The goal opens every step unchanged, so the server can reuse its cached prefix")
    func stablePrefix() async throws {
        let backend = ScriptedBackend(reads(12))
        let runner = makeRunner(backend)
        runner.journal = try journal()
        _ = try await runner.send(Self.goal.prompt, system: "s") { _ in }
        let firsts = backend.seen.map(\.first)
        #expect(Set(firsts.map { "\(String(describing: $0))" }).count == 1)
        #expect(firsts.first == .user(Self.goal.prompt))
        #expect(backend.systems.allSatisfy { $0.contains(JobView.instructions) })
    }

    @Test("The recap ends the newest result: steps, earlier count, notes and open checks")
    func recap() async throws {
        let backend = ScriptedBackend(reads(12) { $0 == 1 ? "Note: INV-31 is 1,250 rupees\nLooking again." : "" })
        let runner = makeRunner(backend)
        runner.journal = try journal()
        _ = try await runner.send(Self.goal.prompt, system: "s") { _ in }
        guard let last = backend.seen.last, case .results(let results)? = last.last else { Issue.record("no results"); return }
        let text = results.last?.content ?? ""
        #expect(text.contains("[Job progress, from Chirkut, not from the tool]"))
        #expect(text.contains("Steps so far:\n(4 earlier steps)\n5. Looked with ui_snapshot: worked\n6. Click the button “Next”: worked"))
        #expect(text.contains("12. Click the button “Next”: worked"))
        #expect(text.contains("Your notes:\n- INV-31 is 1,250 rupees"))
        #expect(text.hasSuffix("Still to check:\n- All 40 are filed\n- The total is saved"))
        // Only the last two steps are there in full: goal, then two turns with their results.
        #expect(last.count == 5)
    }

    @Test("A failed step is one line with the first line of what went wrong")
    func failureLine() {
        let job: [AgentMessage] = [
            .user("goal"),
            .assistant(text: "", calls: [ToolCall(id: "a", name: "ui_type", arguments: #"{"text":"hi"}"#)], rawAnthropic: nil),
            .results([ToolResult(callID: "a", name: "ui_type", content: "No text field is focused.\nTry clicking one first.", isError: true)]),
        ]
        let lines = JobView.lines(job, upTo: job.endIndex) { "Type “\(($0.arguments.contains("hi") ? "hi" : ""))”" }
        #expect(lines == ["Type “hi”: failed: No text field is focused."])
    }

    @Test("A nudge older than the last two steps stays in view, after the goal")
    func nudgeKept() {
        func step(_ id: String) -> [AgentMessage] {
            [.assistant(text: "", calls: [ToolCall(id: id, name: "ui_snapshot", arguments: "{}")], rawAnthropic: nil),
             .results([ToolResult(callID: id, name: "ui_snapshot", content: "screen", isError: false)])]
        }
        let messages: [AgentMessage] = [.user("earlier chat"), .assistant(text: "hi", calls: [], rawAnthropic: nil), .user("goal")]
            + step("a") + [.assistant(text: "I looked.", calls: [], rawAnthropic: nil), .user("Finish it.")] + step("b") + step("c") + step("d")
        let view = JobView.build(messages, goal: "goal", checklist: []) { _ in "Looked" }
        #expect(view.first == .user("goal"))
        #expect(view[2] == .user("Finish it."))
        #expect(view.count == 7)
    }

    @Test("A job may take 50 steps; a request still stops at 25")
    func stepCap() async throws {
        let runner = makeRunner(ScriptedBackend(reads(80)))
        runner.journal = try journal()
        _ = try await runner.send(Self.goal.prompt, system: "s") { _ in }
        #expect(runner.stepSizes.count == AgentRunner.jobSteps)
        #expect(runner.stoppedBy == .stepLimit)
    }

    @Test("Each step is described once, when it runs: describing must not touch the tool again every step")
    func describedOnce() async throws {
        // The click tool's summary resolves its ref, and a stale ref used to make it take a new snapshot. Re-describing
        // earlier clicks at every step invalidated the model's fresh refs, and every click of a job failed (iMac, 2026-12-17).
        final class CountingPress: AgentTool {
            let spec = ToolSpec(name: "ui_click", description: "Press", parameters: [ToolParameter("label", .string, "Label"), ToolParameter("ref", .string, "Ref")], effect: .action)
            var summaries = 0
            func run(_ arguments: [String: Any]) async throws -> String { "Pressed." }
            func summary(_ arguments: [String: Any]) -> String { summaries += 1; return "Click “\(arguments["label"] as? String ?? "")”" }
        }
        let press = CountingPress()
        let runner = AgentRunner(backend: ScriptedBackend(reads(20)), tools: [BigReadTool(), press])
        runner.approve = { _, _ in true }
        runner.journal = try journal()
        _ = try await runner.send(Self.goal.prompt, system: "s") { _ in }
        // 10 clicks: once when described as it starts, once for the approval card, nothing more.
        #expect(press.summaries <= 20, "summaries: \(press.summaries)")
    }

    func says(_ text: String) -> AgentTurn { AgentTurn(text: text, calls: [], rawAnthropic: nil, stopReason: "end_turn") }

    @Test("A job that only says its next step is told to do it, with its steps and notes; then it goes on")
    func announcedStep() async throws {
        let backend = ScriptedBackend([reads(1) { _ in "Note: INV-31 is 1,250 rupees" }[0], says("I see the tabs. I will now click the Next button."), reads(2)[1], says("Filed.")])
        let runner = makeRunner(backend)
        runner.journal = try journal()
        let answer = try await runner.send(Self.goal.prompt, system: "s") { _ in }
        #expect(answer == "Filed.")
        #expect(backend.seen.count == 4)
        #expect(backend.mustCall)
        guard case .user(let nudge)? = backend.seen[2].last else { Issue.record("not sent on"); return }
        #expect(nudge.hasPrefix(AgentRunner.doItNow))
        #expect(nudge.contains("Steps so far:\n1. Looked with ui_snapshot: worked") && nudge.contains("- INV-31 is 1,250 rupees"))
    }

    @Test("Sent on a few times only, never outside a job, never after the user said no")
    func announcedStepLimits() async throws {
        let talk = Array(repeating: says("I will click it now."), count: 20)
        let stubborn = ScriptedBackend(talk), runner = makeRunner(stubborn)
        runner.journal = try journal()
        _ = try await runner.send(Self.goal.prompt, system: "s") { _ in }
        #expect(stubborn.seen.count == AgentRunner.sendOnLimit + 1)

        let chat = ScriptedBackend(talk)
        _ = try await makeRunner(chat).send("hello", system: "s") { _ in }
        #expect(chat.seen.count == 1)

        let declined = ScriptedBackend([reads(2)[1]] + talk), refused = makeRunner(declined)
        refused.approve = { _, _ in false }
        refused.journal = try journal()
        _ = try await refused.send(Self.goal.prompt, system: "s") { _ in }
        #expect(declined.seen.count == 2)
    }

    @Test("What counts as announcing a step", arguments: [
        ("I still need the amounts. I will now click the Inbox tab in Suite Desk.", true),
        ("I see the message. Now I\u{2019}ll look at the controls to find where to write a draft.", true),
        ("I've switched to the Inbox tab. Now I need to find Kabir's invoice.", true),
        ("The mail draft has been saved and starred.", false),
        ("I will click Save. The amount was typed. It is saved and the tab shows 3,400.", false),
        ("All done. I'll be here if you need anything.", false),
        ("I need to know one thing. Which Ravi do you mean?", false),
        ("It is saved. Let me know if you want more.", false),
    ])
    func announces(text: String, expected: Bool) {
        #expect(AgentRunner.announcesStep(text) == expected)
    }

    @Test("The goal alone never carries the recap: every step opens with the same words")
    func goalStaysPlain() {
        let checks = [ChecklistItem(check: "Saved", passes: false)]
        #expect(JobView.build([.user("goal")], goal: "goal", checklist: checks) { _ in "" } == [.user("goal")])
    }
}
