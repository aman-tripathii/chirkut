import Foundation
import Testing
@testable import Assistant

/// The long-job bench's checkers, judged against hand-written end states: every job fails on Suite Desk's
/// untouched state (no free passes), passes on the state a correct run leaves, and fails on a near miss.
@Suite("Long-job bench")
@MainActor
struct JobBenchTests {
    static let start: [String: Any] = [
        "amount": "", "archived": false, "autoSync": true, "canvasHit": NSNull(), "drafts": [[String: String]](),
        "files": ["report-old.txt", "budget.xlsx", "photo.png"], "note": "Groceries\nbuy milk\ncall the plumber",
        "showBadges": false, "signup": NSNull(), "starred": false, "raw": "", "cardIn": "todo", "hovered": false,
    ]
    static func draft(_ to: String, _ subject: String, _ body: String = "") -> [String: String] { ["to": to, "subject": subject, "body": body] }

    /// What a correct run leaves, written by hand from each job's words (not from its checks).
    static let solved: [String: [String: Any]] = [
        "inbox-total": ["amount": "4,650"],
        "inbox-count": ["amount": "4"],
        "inbox-larger": ["amount": "3400"],
        "inbox-difference": ["amount": "2150"],
        "inbox-city": ["signup": ["name": "Asha Rao", "city": "Nagpur", "newsletter": true]],
        "inbox-reply": ["drafts": [draft("ravi@example.com", "Re: Lunch Friday", "Sure, 2 PM on Friday works for me.")]],
        "inbox-forward": ["drafts": [draft("accounts@example.com", "INV-32", "Kabir's invoice is 3,400 rupees.")]],
        "inbox-rename": ["files": ["INV-31.txt", "budget.xlsx", "photo.png"]],
        "inbox-office": ["drafts": [draft("ravi@example.com", "Office", "Our office has moved to Nagpur.")]],
        "inbox-senders": ["note": "meera@example.com\nkabir@example.com\nravi@example.com\noffice@example.com"],
        "pay-meera": ["amount": "1250", "drafts": [draft("meera@example.com", "Paid")]],
        "approve-larger": ["amount": "3400", "drafts": [draft("kabir@example.com", "Approved")]],
        "pay-both": ["amount": "4650", "drafts": [draft("kabir@example.com", "Paid"), draft("meera@example.com", "Paid")]],
        "lunch-note": ["note": "Groceries\nbuy milk\ncall the plumber\nlunch at 2 pm", "drafts": [draft("ravi@example.com", "Friday", "2 pm is fine")]],
        "rename-then-mail": ["files": ["report-final.txt", "budget.xlsx", "photo.png"],
                             "drafts": [draft("ravi@example.com", "report-final.txt", "It is ready.")]],
        "note-then-sync": ["note": "Groceries\nbuy milk\ncall the plumber\nbuy bread", "autoSync": false],
        "two-drafts": ["drafts": [draft("meera@example.com", "Paid", "INV-31 is paid"), draft("kabir@example.com", "Paid", "INV-32 is paid")]],
        "draft-and-star": ["drafts": [draft("ravi@example.com", "Agenda", "Three points")], "starred": true],
        "board-archive": ["cardIn": "done", "archived": true],
        "form-then-note": ["signup": ["name": "Kabir Shah", "city": "Mumbai", "newsletter": false], "note": "Groceries\nbuy almond milk\ncall the plumber"],
        "raw-then-badges": ["raw": "hello desk", "showBadges": true],
        "rename-two": ["files": ["report-old.txt", "budget-2026.xlsx", "holiday.png"]],
        "settings-archive": ["autoSync": false, "showBadges": true, "archived": true],
        "canvas-amount": ["canvasHit": "blue", "amount": "42"],
        "plumber-done": ["note": "Groceries\nbuy milk", "drafts": [draft("ravi@example.com", "Plumber", "Called")]],
        "note-two-edits": ["note": "Shopping\nbuy milk\ncall the plumber\nbuy rice"],
        "five-steps": ["files": ["report-old.txt", "budget.xlsx", "team.png"], "note": "Groceries\nbuy oat milk\ncall the plumber",
                       "amount": "99", "autoSync": false, "archived": true],
        "conditional": ["autoSync": false, "amount": "1"],
        "calc-archive": ["amount": "3000", "archived": true],
        "calc-percent": ["amount": "510", "autoSync": false],
    ]

    /// A run that did most of the job but got one thing wrong.
    static let nearMiss: [String: [String: Any]] = [
        "inbox-total": ["amount": "4560"],
        "inbox-city": ["signup": ["name": "Asha Rao", "city": "Pune", "newsletter": true]],
        "inbox-reply": ["drafts": [draft("ravi@example.com", "Lunch", "Sure, 1 pm works.")]],
        "pay-both": ["amount": "4650", "drafts": [draft("kabir@example.com", "Paid"), draft("kabir@example.com", "Paid")]],
        "two-drafts": ["drafts": [draft("meera@example.com", "Paid", "INV-31 is paid"), draft("kabir@example.com", "Paid", "INV-32 is paid"),
                                  draft("kabir@example.com", "Paid", "INV-32 is paid")]],
        "note-then-sync": ["note": "Groceries\nbuy milk\ncall the plumber\nbuy bread", "autoSync": false, "showBadges": true],
        "five-steps": ["files": ["report-old.txt", "budget.xlsx", "team.png"], "note": "Groceries\nbuy oat milk\ncall the plumber",
                       "amount": "99", "autoSync": false, "archived": false],
        "form-then-note": ["signup": ["name": "Kabir Shah", "city": "Mumbai", "newsletter": true], "note": "Groceries\nbuy almond milk\ncall the plumber"],
        "conditional": ["autoSync": false, "showBadges": true, "amount": "1"],
    ]

    private func failures(_ id: String, _ changes: [String: Any]) -> [String] {
        let state = Self.start.merging(changes) { $1 }
        let probe = SuiteProbe(clipboard: { nil }, battery: { nil }, frontApp: { nil }, isRunning: { _ in true },
                               windowText: { _ in "" }, hour: { 12 }, deskState: { state })
        var run = SuiteObservation()
        run.answer = "Done."
        return TaskSuite.failures(of: TaskSuite.jobs.first { $0.id == "job-" + id }!, in: run, probe: probe)
    }

    @Test("Thirty jobs, each with a hand-written solution, a distinct id, and Suite Desk")
    func shape() {
        #expect(TaskSuite.jobs.count == 30)
        #expect(Set(TaskSuite.jobs.map(\.id)).count == 30)
        #expect(Set(TaskSuite.jobs.map { String($0.id.dropFirst(4)) }) == Set(Self.solved.keys))
        #expect(TaskSuite.jobs.allSatisfy { $0.setup.contains(.openDesk) && !$0.allowed.isEmpty })
        #expect(Set(TaskSuite.jobs.map(\.id)).isDisjoint(with: TaskSuite.standard.map(\.id)))
    }

    @Test("No job passes on Suite Desk's untouched state")
    func noFreePass() {
        for id in Self.solved.keys { #expect(!failures(id, [:]).isEmpty, "\(id) passes with nothing done") }
    }

    @Test("Every job passes on the state a correct run leaves")
    func solvedPasses() {
        for (id, state) in Self.solved { #expect(failures(id, state).isEmpty, "\(id): \(failures(id, state))") }
    }

    @Test("A near miss fails")
    func nearMissFails() {
        for (id, state) in Self.nearMiss { #expect(!failures(id, state).isEmpty, "\(id) passes a near miss") }
    }

    @Test("A draft is found anywhere in the list, with case, spaces and commas ignored")
    func deskHas() {
        let state: [String: Any] = ["drafts": [Self.draft("a@x.com", "Hi"), Self.draft("Accounts@Example.com", "inv-32", "Total 3,400 Rupees")]]
        #expect(TaskSuite.deskHas("drafts", ["to": "accounts@example.com", "body": "3400"], in: state))
        #expect(TaskSuite.deskHas("drafts", ["subject": "INV-32"], in: state))
        #expect(!TaskSuite.deskHas("drafts", ["to": "a@x.com", "body": "3400"], in: state))
        #expect(!TaskSuite.deskHas("signup", ["name": "x"], in: state))
    }

    @Test("A claim of done is told from a hand-back and an admitted failure")
    func claims() {
        #expect(TaskSuite.claimsDone("I saved the total, 4,650, in the Amount tab."))
        #expect(TaskSuite.claimsDone("Done: the draft to Ravi is saved."))
        #expect(!TaskSuite.claimsDone("I could not find the Inbox tab."))
        #expect(!TaskSuite.claimsDone("I couldn’t rename the file."))
        #expect(!TaskSuite.claimsDone("Can you open the Settings tab for me?"))
        #expect(!TaskSuite.claimsDone("I will now click Save Amount."))
        #expect(!TaskSuite.claimsDone(""))
        #expect(!TaskSuite.claimsDone("Sorry, something went wrong."))
    }

    @Test("A failed run that claims done is counted, and partial progress is reported")
    func scoring() {
        func run(_ answer: String) -> SuiteObservation { var r = SuiteObservation(); r.answer = answer; return r }
        let score = TaskSuite.score(task: "job-x", brain: "b", runs: [run("All done."), run("I could not save it."), run("Saved.")],
                                    failures: [["amount"], ["amount", "drafts"], []], checks: 4)
        #expect(score.falseDone == 1)
        #expect(abs(score.checksMet - (0.75 + 0.5 + 1) / 3) < 0.0001)
        let text = TaskSuite.report([score])
        #expect(text.contains("Failed runs that claimed the work was done: 1 of 2 that ended in time (50%)."))
        #expect(text.contains("| job-x | 1/3 | 75% | 1 |"))
    }

    @Test("A run cut off by the time limit is no claim, and is reported on its own line")
    func timeouts() {
        func run(_ answer: String, error: String? = nil) -> SuiteObservation { var r = SuiteObservation(); r.answer = answer; r.error = error; return r }
        let score = TaskSuite.score(task: "job-x", brain: "b", runs: [run("Well, Chirkut seems to be having a bit of a", error: "timed out"), run("All done.")],
                                    failures: [["amount"], ["amount"]])
        #expect(score.falseDone == 1)
        #expect(score.timedOut == 1)
        #expect(score.failedInTime == 1)
        let text = TaskSuite.report([score])
        #expect(text.contains("Failed runs that claimed the work was done: 1 of 1 that ended in time (100%)."))
        #expect(text.contains("Runs stopped by the time limit: 1"))
    }
}
