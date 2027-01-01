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

    @Test("The goal, the plan and dead refs do not take a note's place; facts do")
    func notesAreFacts() {
        let goal = "Rename report-old.txt to the invoice number in Meera's Inbox message followed by .txt, like INV-00.txt."
        let said = """
        Note: The user wants to rename 'report-old.txt' to an invoice number, like 'INV-00.txt'.
        Note: The next step is to click the tab \u{201C}Files\u{201D}.
        Note: I need to switch to the "Inbox" tab.
        Note: The text field for the name is `sxbj:e11`.
        Note: Meera's invoice is INV-31
        Note: The user wants the larger amount, which is 3,400 rupees.
        Note: The office moved to Nagpur.
        """
        #expect(JobView.notes([.user(goal), .assistant(text: said, calls: [], rawAnthropic: nil)])
            == ["Meera's invoice is INV-31", "The user wants the larger amount, which is 3,400 rupees.", "The office moved to Nagpur."])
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

    @Test("A click that did nothing is not listed as worked, and a job that is sent on keeps its notes")
    func nothingChangedAndNudged() {
        let click = ToolCall(id: "a", name: "click_text", arguments: "{}"), save = ToolCall(id: "b", name: "ui_click", arguments: "{}")
        var job: [AgentMessage] = [.user("Reply to Ravi"),
                                   .assistant(text: "Note: Ravi asks for 2 pm", calls: [click], rawAnthropic: nil),
                                   .results([ToolResult(callID: "a", name: "click_text", content: "Clicked it. " + ClickTextTool.nothingChanged + ": plain text.", isError: false)]),
                                   .assistant(text: "", calls: [save], rawAnthropic: nil),
                                   .results([ToolResult(callID: "b", name: "ui_click", content: "Clicked Save. " + UIClickTool.pressedNoChange, isError: false)])]
        #expect(JobView.lines(job, upTo: job.endIndex) { $0.name } == ["click_text: nothing changed", "ui_click: worked"])
        job.append(.user("(Not said by the user: go on.)"))
        guard case .user(let last)? = JobView.build(job, goal: "Reply to Ravi", checklist: [], describe: { $0.name }).last else { Issue.record("no nudge"); return }
        #expect(last.hasPrefix("(Not said by the user: go on.)\n\n[Job progress") && last.contains("- Ravi asks for 2 pm"))
        // The goal itself, before any step, is sent as it is.
        guard case .user(let first)? = JobView.build([job[0]], goal: "Reply to Ravi", checklist: [ChecklistItem(check: "sent", passes: false)], describe: { $0.name }).last else { Issue.record("no goal"); return }
        #expect(first == "Reply to Ravi")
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

    @Test("A request is cut into its parts only where a new thing to do starts")
    func parts() {
        #expect(JobView.parts("Find Meera's invoice amount in Suite Desk's Inbox, save it in the Amount tab, then save a mail draft to her with the subject Paid.")
            == ["Find Meera's invoice amount in Suite Desk's Inbox", "save it in the Amount tab", "save a mail draft to her with the subject Paid."])
        #expect(JobView.parts("In Suite Desk, add a line buy bread to the end of the note, then turn off Auto Sync in the settings.")
            == ["In Suite Desk, add a line buy bread to the end of the note", "turn off Auto Sync in the settings."])
        #expect(JobView.parts("Read Ravi's message in the Inbox and save a mail draft replying to him.") == ["Read Ravi's message in the Inbox", "save a mail draft replying to him."])
        #expect(JobView.parts("If Auto Sync is on, turn it off; if Show Badges is off, leave it off. Then save 1 in the Amount tab.")
            == ["If Auto Sync is on, turn it off; if Show Badges is off, leave it off", "save 1 in the Amount tab."])
        for one in ["Change buy milk to buy oat milk in the note.", "Tidy the desktop", "", "Kal Ravi ko mail bhejna hai"] { #expect(JobView.parts(one).isEmpty, "\(one)") }
    }

    @Test("The model itself gets the progress and the parts after a nudge, together with the time note")
    func nudgeReachesTheModel() async throws {
        let backend = ScriptedBackend(reads(2) + [AgentTurn(text: "I will now go on.", calls: [], rawAnthropic: nil, stopReason: "end_turn")])
        let runner = makeRunner(backend)
        runner.journal = try JobJournal.start(GoalContract(outcome: "Save the total, then star the draft"), at: FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-jobs-\(UUID().uuidString)/job.jsonl"))
        _ = try await runner.send("Save the total, then star the draft", system: "s", note: "(Not said by the user: it is noon)") { _ in }
        _ = try await runner.send("(Not said by the user: go on.)", system: "s", note: "(Not said by the user: it is noon)") { _ in }
        guard case .user(let last)? = backend.seen.last?.last else { Issue.record("no nudge"); return }
        #expect(last.hasPrefix("(Not said by the user: go on.)") && last.hasSuffix("(Not said by the user: it is noon)"))
        #expect(last.contains("Steps so far:") && last.contains("part by part:\n- Save the total\n- star the draft"))
    }
}
