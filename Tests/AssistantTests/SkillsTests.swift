import Foundation
import Testing
@testable import Assistant

/// Slice 7.7, part 1: skills drafted from confirmed jobs, offered only once approved.
@Suite("Skills", .serialized)
@MainActor
struct SkillsTests {
    static func book() -> SkillBook {
        SkillBook(url: FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-skills-\(UUID().uuidString)/Skills.json"))
    }

    @Test("Steps come from the actions that worked, in order, repeats in a row folded; none or too many: no skill")
    func steps() {
        let events: [JobEvent] = [
            .approvalAsked(callID: "1", title: "Ui click", detail: "Click the tab “Inbox” in Suite Desk"), .actionFinished(callID: "1", ok: true),
            .approvalAsked(callID: "2", title: "Ui click", detail: "Click the tab “Inbox” in Suite Desk"), .actionFinished(callID: "2", ok: true),
            .approvalAsked(callID: "3", title: "Ui type", detail: "Type 4650 into “Amount”"), .actionFinished(callID: "3", ok: false),
            .approvalAsked(callID: "4", title: "Ui type", detail: "Type 4650 into “Amount”"), .actionFinished(callID: "4", ok: true),
            .approvalAsked(callID: "5", title: "Ui click", detail: "Click the button “Send” in Mail"), .approvalAnswered(callID: "5", allow: false),
        ]
        #expect(SkillDraft.steps(from: events) == ["Click the tab “Inbox” in Suite Desk", "Type 4650 into “Amount”"])
        #expect(SkillDraft.steps(from: [.approvalAsked(callID: "1", title: "t", detail: "d"), .actionFinished(callID: "1", ok: false)]) == nil)
        let long = (0..<13).flatMap { [JobEvent.approvalAsked(callID: "\($0)", title: "t", detail: "step \($0)"), .actionFinished(callID: "\($0)", ok: true)] }
        #expect(SkillDraft.steps(from: long) == nil)
    }

    @Test("Alike goals share most words; small words and the job: label do not count")
    func likeness() {
        let total = "job: Add up the two invoices in Suite Desk's Inbox and save the total in the Amount tab."
        #expect(SkillBook.likeness(total, "Add up the two invoices in Suite Desk's Inbox and save the total in the Amount tab") == 1)
        #expect(SkillBook.likeness(total, "Find the larger of the two invoices in Suite Desk's Inbox and save it in the Amount tab") < SkillBook.threshold)
        #expect(SkillBook.likeness("", total) == 0)
    }

    @Test("Staged skills are never offered; approved ones are, for alike goals only")
    func approval() {
        let book = Self.book()
        let goal = "Add up the two invoices in Suite Desk's Inbox and save the total in the Amount tab."
        let staged = try! #require(book.stage(goal: goal, steps: ["a", "b"], source: nil))
        #expect(book.match(goal) == nil, "no skill works before the user approves it")
        book.approve(staged.id)
        #expect(book.match(goal)?.id == staged.id)
        #expect(book.match("Find the larger of the two invoices in Suite Desk's Inbox and save it in the Amount tab") == nil)
        #expect(book.stage(goal: goal, steps: ["a"], source: nil) == nil, "an approved skill already covers it")
        book.remove(staged.id)
        #expect(book.match(goal) == nil && book.skills.isEmpty)
    }

    @Test("A staged draft is replaced only by a shorter way; the book survives a restart, file mode 600")
    func staging() throws {
        let book = Self.book()
        let goal = "Rename report-old.txt in Suite Desk's Files tab"
        let first = try #require(book.stage(goal: goal, steps: ["a", "b", "c"], source: nil))
        #expect(book.stage(goal: goal, steps: ["x", "y", "z", "w"], source: nil) == nil)
        #expect(book.stage(goal: goal, steps: ["a", "c"], source: nil)?.id == first.id)
        #expect(book.skills.count == 1 && book.skills[0].steps == ["a", "c"])
        book.used(first.id, done: true)
        book.used(first.id, done: false)
        let again = SkillBook(url: book.url)
        #expect(again.skills.first?.uses == 2 && again.skills.first?.successes == 1)
        #expect(try FileManager.default.attributesOfItem(atPath: book.url.path)[.posixPermissions] as? Int == 0o600)
    }

    final class PressTool: AgentTool {
        let spec = ToolSpec(name: "ui_click", description: "Press", parameters: [ToolParameter("label", .string, "Label")], effect: .action)
        func run(_ arguments: [String: Any]) async throws -> String { "Pressed" }
        func summary(_ arguments: [String: Any]) -> String { "Click the tab “\(arguments["label"] as? String ?? "")” in Suite Desk" }
    }

    func job(_ book: SkillBook, done: Bool = true) async throws -> (AgentChatProvider, ScriptedBackend) {
        let backend = ScriptedBackend([
            AgentTurn(text: "", calls: [ToolCall(id: UUID().uuidString, name: "ui_click", arguments: #"{"label":"Inbox"}"#)], rawAnthropic: nil, stopReason: "tool_calls"),
            AgentTurn(text: "", calls: [ToolCall(id: UUID().uuidString, name: "ui_click", arguments: #"{"label":"Amount"}"#)], rawAnthropic: nil, stopReason: "tool_calls"),
            AgentTurn(text: "Saved.", calls: [], rawAnthropic: nil, stopReason: "end_turn"),
        ])
        let provider = AgentChatProvider(id: "t", displayName: "t", isOnDevice: false, tools: [PressTool(), ScreenTool("Suite Desk\nAmount: 4650")], status: { .ready }) { backend }
        provider.approve = { _, _ in true }
        provider.jobs = JobStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-jobs-\(UUID().uuidString)", isDirectory: true))
        provider.skills = book
        provider.screenJudge = { _, _ in done }
        for try await _ in provider.reply(to: "job: Add up the two invoices in Suite Desk's Inbox and save the total in the Amount tab") {}
        return (provider, backend)
    }

    static func asked(_ backend: ScriptedBackend) -> String {
        backend.seen[0].compactMap { if case .user(let text) = $0 { text } else { nil } }.last ?? ""
    }

    @Test("End to end: a confirmed job stages its steps; nothing is offered until approved; then the next job gets them and the use is counted")
    func endToEnd() async throws {
        let book = Self.book()
        let (_, firstBackend) = try await job(book)
        #expect(!Self.asked(firstBackend).contains("approved these steps"))
        try #require(book.skills.count == 1)
        #expect(book.skills[0].status == .staged)
        #expect(book.skills[0].steps == ["Click the tab “Inbox” in Suite Desk", "Click the tab “Amount” in Suite Desk"])
        let (_, waiting) = try await job(book)
        #expect(!Self.asked(waiting).contains("approved these steps"), "a staged skill is not offered")
        book.approve(book.skills[0].id)
        let (third, offered) = try await job(book)
        #expect(Self.asked(offered).contains("The user approved these steps for a job like this one"))
        #expect(Self.asked(offered).contains("1. Click the tab “Inbox” in Suite Desk"))
        #expect(third.lastSkill == book.skills[0].id && book.skills[0].uses == 1 && book.skills[0].successes == 1)
    }

    @Test("Each step's request shows the skill with the done steps ticked and the next one marked")
    func progress() async throws {
        let book = Self.book()
        _ = try await job(book)
        book.approve(try #require(book.skills.first).id)
        let (_, backend) = try await job(book)
        func asked(_ step: Int) -> String { backend.seen[step].compactMap { if case .user(let text) = $0 { text } else { nil } }.last ?? "" }
        #expect(asked(0).contains("1. Click the tab “Inbox” in Suite Desk (next)"))
        #expect(asked(1).contains("1. Click the tab “Inbox” in Suite Desk (done)"))
        #expect(asked(1).contains("2. Click the tab “Amount” in Suite Desk (next)"))
        #expect(asked(1).contains("Never redo a done step"))
        #expect(asked(2).contains("All these steps are done"))
    }

    @Test("Done steps are matched in order; an action off the list or out of order ticks nothing")
    func doneCount() {
        let steps = ["Click A", "Click B", "Click C"]
        #expect(SkillBook.doneCount(steps, actions: []) == 0)
        #expect(SkillBook.doneCount(steps, actions: ["Click A", "Type x", "Click B"]) == 2)
        #expect(SkillBook.doneCount(steps, actions: ["Click B", "Click C"]) == 0)
        #expect(SkillBook.doneCount(steps, actions: ["Click A", "Click A", "Click B", "Click C", "Click C"]) == 3)
    }

    @Test("A success confirmed elsewhere counts once per use, never more than the uses")
    func confirmed() {
        let book = Self.book()
        let skill = Skill(goal: "Add up the invoices", steps: ["Click A"], status: .approved)
        book.stage(goal: skill.goal, steps: skill.steps, source: nil)
        let id = book.skills[0].id
        book.approve(id)
        book.used(id, done: false)
        book.confirmed(id)
        book.confirmed(id)
        #expect(book.skills[0].uses == 1 && book.skills[0].successes == 1)
    }

    @Test("A job reports each finished action with its card text, for the voice that says its progress")
    func jobReportsActions() async throws {
        var heard: [(String, Bool)] = []
        JobActivity.onAction = { heard.append(($0, $1)) }
        defer { JobActivity.onAction = nil }
        _ = try await job(Self.book())
        // Other suites run jobs at the same time and report to the same hook: this job's two actions, in order, worked.
        let mine = heard.filter { $0.0.hasPrefix("Click the tab “Inbox”") || $0.0.hasPrefix("Click the tab “Amount”") }
        let summaries = mine.map { $0.0 }, worked = mine.allSatisfy { $0.1 }
        #expect(summaries == ["Click the tab “Inbox” in Suite Desk", "Click the tab “Amount” in Suite Desk"])
        #expect(worked)
    }

    @Test("An unconfirmed job stages nothing")
    func unconfirmed() async throws {
        let book = Self.book()
        _ = try await job(book, done: false)
        #expect(book.skills.isEmpty)
    }
}
