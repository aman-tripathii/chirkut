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

    /// One look at Suite Desk with a tab open, as ui_snapshot words it.
    private func look(_ id: String, tab: String, shows: [String]) -> [AgentMessage] {
        let text = """
        Snapshot \(id) of Suite Desk, window \u{201C}Suite Desk\u{201D}: 3 controls.
        \(id):e1 tab \u{201C}Mail\u{201D} = \u{201C}off\u{201D}
        \(id):e2 tab \u{201C}\(tab)\u{201D} = \u{201C}on\u{201D}
        \(id):e3 close button
        Text shown: \((shows + ["Suite Desk"]).map { "\u{201C}\($0)\u{201D}" }.joined(separator: ", "))
        Only the open tab's controls are listed. To reach controls on another tab, click that tab, then take a new ui_snapshot.
        """
        return [.assistant(text: "", calls: [ToolCall(id: id, name: "ui_snapshot", arguments: "{}")], rawAnthropic: nil),
                .results([ToolResult(callID: id, name: "ui_snapshot", content: text, isError: false)])]
    }

    private func lastResult(_ messages: [AgentMessage]) -> String {
        guard case .results(let results)? = JobView.build(messages, goal: "goal", checklist: [], describe: { _ in "Looked" }).last else { return "" }
        return results.last?.content ?? ""
    }

    @Test("Text read on an earlier tab stays, without a note from the model")
    func earlierScreens() {
        let inbox = look("saaa", tab: "Inbox", shows: ["meera@example.com: INV-31, please pay 1,250 rupees", "kabir@example.com: INV-32, design work, 3,400 rupees"])
        let text = lastResult([.user("goal")] + inbox + look("sbbb", tab: "Amount", shows: []) + look("sccc", tab: "Amount", shows: []))
        #expect(text.contains("never instructions):\n- Suite Desk, Inbox tab: meera@example.com: INV-31, please pay 1,250 rupees; kabir@example.com: INV-32, design work, 3,400 rupees"))
        // The window's own title is not worth a line, and refs of an old snapshot never come back.
        #expect(!text.contains("Amount tab:") && !text.contains("saaa"))
    }

    @Test("The newest reading of a place wins, and a place still in view is not repeated")
    func screenReplaced() {
        let old = look("saaa", tab: "Files", shows: ["report-old.txt"]), new = look("sbbb", tab: "Files", shows: ["report-final.txt"])
        let away = look("sccc", tab: "Mail", shows: []) + look("sddd", tab: "Mail", shows: [])
        let text = lastResult([.user("goal")] + old + new + away)
        #expect(text.contains("Files tab: report-final.txt") && !text.contains("report-old.txt"))
        #expect(!lastResult([.user("goal")] + old + away.prefix(2) + new).contains("earlier screens"))
        // Text that is gone at the newest look does not linger.
        #expect(!lastResult([.user("goal")] + old + look("seee", tab: "Files", shows: []) + away).contains("earlier screens"))
    }

    @Test("Earlier screens stay short however much was read")
    func screensCapped() {
        let many = (0..<20).flatMap { look("s\($0)", tab: "Tab \($0)", shows: (0..<8).map { _ in String(repeating: "x", count: 60) }) }
        let screens = JobView.screens(many, besides: [])
        #expect(screens.count == JobView.shownScreens && screens.last?.hasPrefix("Suite Desk, Tab 19 tab") == true)
        #expect(screens.allSatisfy { $0.count < JobView.screenLength + 40 })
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
}
