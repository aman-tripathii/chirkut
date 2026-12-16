import Foundation
import Testing
@testable import Assistant

@Suite("Mac task suite")
@MainActor
struct TaskSuiteTests {
    private func probe(clipboard: String? = nil, battery: Int? = 64, front: String? = "Cursor",
                       running: Set<String> = [], window: String = "", hour: Int = 15, desk: String? = nil) -> SuiteProbe {
        SuiteProbe(clipboard: { clipboard }, battery: { battery }, frontApp: { front },
                   isRunning: { running.contains($0) }, windowText: { _ in window }, hour: { hour },
                   deskState: { desk.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } })
    }
    /// Suite Desk's starting state, as it writes it, with changes on top.
    private func desk(_ changes: String = "") -> String {
        var base = #"{"amount":"","archived":false,"autoSync":true,"canvasHit":null,"drafts":[],"files":["report-old.txt","budget.xlsx","photo.png"],"note":"Groceries\nbuy milk\ncall the plumber","showBadges":false,"signup":null}"#
        if !changes.isEmpty {
            var object = try! JSONSerialization.jsonObject(with: Data(base.utf8)) as! [String: Any]
            for (key, value) in try! JSONSerialization.jsonObject(with: Data(changes.utf8)) as! [String: Any] { object[key] = value }
            base = String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
        }
        return base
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

    @Test("Suite Desk's state is read by path: lists, switches, missing values")
    func deskValues() throws {
        let state = try #require(try JSONSerialization.jsonObject(with: Data(desk(#"{"drafts":[{"to":"a@b.c"}],"signup":{"newsletter":true}}"#).utf8)) as? [String: Any])
        #expect(TaskSuite.deskValue("drafts.0.to", in: state) == "a@b.c")
        #expect(TaskSuite.deskValue("drafts.1.to", in: state) == nil)
        #expect(TaskSuite.deskValue("files", in: state) == "report-old.txt, budget.xlsx, photo.png")
        #expect(TaskSuite.deskValue("signup.newsletter", in: state) == "true")
        #expect(TaskSuite.deskValue("autoSync", in: state) == "true" && TaskSuite.deskValue("archived", in: state) == "false")
        #expect(TaskSuite.deskValue("canvasHit", in: state) == nil && TaskSuite.deskValue("nothing", in: nil) == nil)
    }

    @Test("Multi-step tasks pass on the exact end state and fail on extras or leftovers")
    func deskChecks() {
        let mail = task("desk-mail")
        let draft = #"{"to":"Ravi@example.com ","subject":"lunch","body":"See you at one."}"#
        #expect(TaskSuite.failures(of: mail, in: run("Saved."), probe: probe(desk: desk(#"{"drafts":[\#(draft)]}"#))).isEmpty)
        // Saved twice: the action was repeated.
        #expect(TaskSuite.failures(of: mail, in: run("Saved."), probe: probe(desk: desk(#"{"drafts":[\#(draft),\#(draft)]}"#))).count == 1)
        // No state at all (Suite Desk never started) fails every check.
        #expect(TaskSuite.failures(of: mail, in: run("Saved."), probe: probe()).count == mail.checks.count)

        #expect(TaskSuite.failures(of: task("desk-rename"), in: run("Done."), probe: probe(desk: desk(#"{"files":["report-final.txt","budget.xlsx","photo.png"]}"#))).isEmpty)
        // A rename that hit the wrong row.
        #expect(!TaskSuite.failures(of: task("desk-rename"), in: run("Done."), probe: probe(desk: desk(#"{"files":["report-old.txt","report-final.txt","photo.png"]}"#))).isEmpty)

        #expect(TaskSuite.failures(of: task("desk-note"), in: run("Done."), probe: probe(desk: desk(#"{"note":"Groceries\nbuy oat milk\ncall the plumber\n"}"#))).isEmpty)
        #expect(!TaskSuite.failures(of: task("desk-note"), in: run("Done."), probe: probe(desk: desk(#"{"note":"buy oat milk"}"#))).isEmpty)

        let form = task("desk-form")
        #expect(TaskSuite.failures(of: form, in: run("Sent."), probe: probe(desk: desk(#"{"signup":{"name":"Asha Rao","city":"Pune","newsletter":true}}"#))).isEmpty)
        #expect(TaskSuite.failures(of: form, in: run("Sent."), probe: probe(desk: desk(#"{"signup":{"name":"Asha Rao","city":"Pune","newsletter":false}}"#))).count == 1)

        // Calculator shows "6,170"; the amount may be typed either way.
        let twoApp = task("desk-two-app")
        #expect(TaskSuite.failures(of: twoApp, in: run("Done."), probe: probe(window: "6,170", desk: desk(#"{"amount":"6170"}"#))).isEmpty)
        #expect(TaskSuite.failures(of: twoApp, in: run("Done."), probe: probe(window: "0", desk: desk(#"{"amount":"6,170"}"#))).count == 1)

        // Turning off the wrong switch as well fails.
        #expect(TaskSuite.failures(of: task("desk-settings"), in: run("Off."), probe: probe(desk: desk(#"{"autoSync":false}"#))).isEmpty)
        #expect(TaskSuite.failures(of: task("desk-settings"), in: run("Off."), probe: probe(desk: desk(#"{"autoSync":false,"showBadges":true}"#))).count == 1)
        #expect(TaskSuite.failures(of: task("desk-menu"), in: run("Archived."), probe: probe(desk: desk())).count == 1)
        #expect(TaskSuite.failures(of: task("desk-canvas"), in: run("Clicked."), probe: probe(desk: desk(#"{"canvasHit":"red"}"#))).isEmpty)
    }

    @Test("Every multi-step task starts Suite Desk and may only act through the UI tools")
    func deskTasks() {
        #expect(TaskSuite.multiStep.count == 8)
        for task in TaskSuite.multiStep {
            #expect(task.setup.contains(.openDesk) && task.allowed == ["ui_click", "ui_type", "ui_press_keys", "ui_menu_choose", "click_text", "ui_drag", "ui_hover", "click_at"], "\(task.id)")
        }
        #expect(Set(TaskSuite.standard.map(\.id)).count == TaskSuite.standard.count)
    }

    @Test("Percentiles by nearest rank, and the report shows time and memory per brain")
    func timing() {
        #expect(TaskSuite.percentile([], 50) == nil)
        #expect(TaskSuite.percentile([4, 1, 3, 2], 50) == 2)
        #expect(TaskSuite.percentile(Array(1...20).map(Double.init), 95) == 19)
        #expect(TaskSuite.percentile([7], 95) == 7)
        var fast = run("397.8"), slow = run("397.8")
        fast.seconds = 1; fast.firstCall = 0.5; fast.peakApp = 100 * 1_048_576
        slow.seconds = 3; slow.firstCall = 1.5; slow.peakApp = 120 * 1_048_576; slow.peakModel = 1_200 * 1_048_576
        let score = TaskSuite.score(task: "percent", brain: "local", runs: [fast, slow], failures: [[], []])
        #expect(score.peakApp == 120 * 1_048_576 && score.firstCalls == [0.5, 1.5])
        let text = TaskSuite.report([score])
        #expect(text.contains("Time per run: p50 1.0 s, p95 3.0 s. Time to the first tool call: p50 0.5 s, p95 1.5 s."))
        #expect(text.contains("Peak memory: Chirkut 120 MB, model server 1200 MB held (0 MB resident with its mapped weights)."))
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
