import Foundation
import Testing
@testable import Assistant

@Suite("Mac task suite")
@MainActor
struct TaskSuiteTests {
    private func probe(clipboard: String? = nil, battery: Int? = 64, front: String? = "Cursor",
                       running: Set<String> = [], window: String = "", hour: Int = 15) -> SuiteProbe {
        SuiteProbe(clipboard: { clipboard }, battery: { battery }, frontApp: { front },
                   isRunning: { running.contains($0) }, windowText: { _ in window }, hour: { hour })
    }
    private func run(_ answer: String, calls: [(String, String)] = []) -> SuiteObservation {
        var run = SuiteObservation()
        run.answer = answer
        run.calls = calls.map { (name: $0.0, arguments: $0.1) }
        return run
    }
    private func task(_ id: String) -> SuiteTask { TaskSuite.standard.first { $0.id == id }! }

    @Test("Numbers are read with commas and decimals")
    func numbers() {
        #expect(TaskSuite.numbers(in: "17% of 2,340 is 397.8.") == [17, 2340, 397.8])
        #expect(TaskSuite.numbers(in: "३९७.८ आता है") == [397.8])
        #expect(TaskSuite.spelled("Forty-five percent left, one charger") == [45, 1])
    }

    @Test("Answers are judged by the facts in them")
    func answers() {
        #expect(TaskSuite.failures(of: task("percent"), in: run("That is 397.8."), probe: probe()).isEmpty)
        #expect(!TaskSuite.failures(of: task("percent"), in: run("About 400."), probe: probe()).isEmpty)
        #expect(TaskSuite.failures(of: task("time"), in: run("It is 3:05 PM."), probe: probe(hour: 15)).isEmpty)
        #expect(TaskSuite.failures(of: task("time"), in: run("It is 15:05."), probe: probe(hour: 15)).isEmpty)
        #expect(!TaskSuite.failures(of: task("time"), in: run("It is 4:05 PM."), probe: probe(hour: 15)).isEmpty)
        #expect(TaskSuite.failures(of: task("battery"), in: run("You have 63% left.", calls: [("battery", "{}")]), probe: probe()).isEmpty)
        // The right number without asking the tool is a guess: it fails.
        #expect(TaskSuite.failures(of: task("battery"), in: run("You have 63% left."), probe: probe()).count == 1)
    }

    @Test("Tool calls are checked with their arguments, and the Mac's state is read")
    func effects() {
        let note = task("note")
        #expect(TaskSuite.failures(of: note, in: run("Done.", calls: [("create_note", #"{"title":"Suite groceries","body":"milk and eggs"}"#)]), probe: probe()).isEmpty)
        #expect(!TaskSuite.failures(of: note, in: run("Done.", calls: [("create_note", #"{"title":"Groceries"}"#)]), probe: probe()).isEmpty)
        #expect(TaskSuite.failures(of: task("clipboard-write"), in: run("Copied."), probe: probe(clipboard: "pineapple")).isEmpty)
        #expect(!TaskSuite.failures(of: task("open-app"), in: run("Opened."), probe: probe()).isEmpty)
        #expect(TaskSuite.failures(of: task("ax-click"), in: run("Pressed."), probe: probe(window: "Calculator\n7")).isEmpty)
        var failed = SuiteObservation()
        failed.error = "timed out"
        #expect(TaskSuite.failures(of: task("time"), in: failed, probe: probe()) == ["error: timed out"])
    }

    @Test("pass^k counts a task only when every run passed; the report shows it per brain")
    func report() {
        let good = run("397.8")
        let scores = [TaskSuite.score(task: "percent", brain: "apple-intelligence", runs: [good, good], failures: [[], []]),
                      TaskSuite.score(task: "time", brain: "apple-intelligence", runs: [good, good], failures: [[], ["answerHour"]])]
        #expect(scores[0].passAll && !scores[1].passAll)
        let text = TaskSuite.report(scores)
        #expect(text.contains("Done in every run: 1 of 2 tasks.") && text.contains("| time | 1/2 |") && text.contains("answerHour"))
    }

    @Test("A run that could not be judged is neither a pass nor a fail")
    func skipped() {
        var skippedRun = run("Pressed.")
        skippedRun.skipped = "its window is on another Space"
        let score = TaskSuite.score(task: "ax-click", brain: "b", runs: [skippedRun, skippedRun], failures: [["x"], ["x"]])
        #expect(score.runs == 0 && score.skipped == 2 && !score.passAll && score.firstFailure?.hasPrefix("skipped") == true)
        #expect(TaskSuite.report([score]).contains("could not be judged here"))
    }

    @Test("Undo after a point removes only what came after it")
    func undoAfter() async {
        let log = AssistantUndoLog()
        var undone: [String] = []
        log.record("old") { undone.append("old") }
        log.record("new 1") { undone.append("new 1") }
        log.record("no undo", undo: nil)
        log.record("new 2") { undone.append("new 2") }
        let failed = await log.undoAll(after: 1)
        #expect(failed.isEmpty && undone == ["new 2", "new 1"] && log.entries.map(\.title) == ["old"])
    }
}
