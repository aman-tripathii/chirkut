import Foundation
import Testing
@testable import Assistant

/// Slice 7.7, part 4: tidying while the user is away, on power, never changing what a job sees without approval.
@Suite("Idle work")
@MainActor
struct IdleWorkTests {
    static func folder() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-idle-\(UUID().uuidString)", isDirectory: true) }

    @MainActor
    final class Harness {
        let dir = IdleWorkTests.folder()
        let work: IdleWork
        let defaults: UserDefaults
        var asked: [String] = []
        var answer = ""

        @MainActor
        init() {
            defaults = UserDefaults(suiteName: "idle-\(UUID().uuidString)")!
            let jobs = JobStore(folder: dir.appendingPathComponent("Jobs", isDirectory: true))
            try? FileManager.default.createDirectory(at: jobs.folder, withIntermediateDirectories: true)
            work = IdleWork(index: RunIndex(url: dir.appendingPathComponent("PastJobs.sqlite")), jobs: jobs,
                            book: SkillBook(url: dir.appendingPathComponent("Skills.json")),
                            memory: JobMemory(url: dir.appendingPathComponent("JobMemory.json")), defaults: defaults)
            work.idleSeconds = { IdleWork.idleAfter }
            work.onPower = { true }
            work.isBusy = { false }
            work.ask = { [unowned self] _, user in self.asked.append(user); return self.answer }
        }
    }

    /// Fills job memory past 80% with lessons that repeat each other.
    static func fill(_ memory: JobMemory) throws {
        for i in 0..<18 {
            try memory.add("Lesson \(i): Suite Desk saves the amount only after the Save Amount button is pressed, so press it once.", seen: [])
        }
        #expect(Double(memory.used) >= Double(JobMemory.limit) * IdleWork.fullEnough)
    }

    @Test("It waits for the user to be away, the power adapter, nothing running, and a day since it last ran")
    func conditions() async {
        let h = Harness()
        h.work.idleSeconds = { 30 }
        #expect(h.work.blocked() == "the user is at the Mac")
        h.work.idleSeconds = { IdleWork.idleAfter }
        h.work.onPower = { false }
        #expect(h.work.blocked() == "on battery")
        h.work.onPower = { true }
        h.work.isBusy = { true }
        #expect(await h.work.tick() == nil)
        h.work.isBusy = { false }
        #expect(await h.work.tick() != nil)
        #expect(h.work.blocked() == "ran less than a day ago")
        h.work.now = { Date().addingTimeInterval(IdleWork.interval + 1) }
        #expect(h.work.blocked() == nil)
    }

    @Test("It indexes job logs the index missed, and counts skills that keep failing")
    func indexAndSkills() async throws {
        let h = Harness()
        let id = UUID()
        for event in RunIndexTests.events("Add up the invoices") { try JobLog(url: h.work.jobs.url(for: id)).append(event) }
        let skill = try #require(h.work.book.stage(goal: "Rename report-old.txt", steps: ["a"], source: nil))
        h.work.book.approve(skill.id)
        for done in [false, false, true] { h.work.book.used(skill.id, done: done) }
        let report = try #require(await h.work.tick())
        #expect(report.indexed == 1 && report.struggling == ["Rename report-old.txt"] && !report.proposed)
        #expect(h.asked.isEmpty, "memory is nearly empty: the model is not asked")
    }

    @Test("Nearly full memory gets a shorter version for approval; nothing changes until Approve")
    func proposal() async throws {
        let h = Harness()
        try Self.fill(h.work.memory)
        let before = h.work.memory.lessons
        h.answer = "Here you go:\n- Suite Desk saves the amount only after Save Amount is pressed, once.\n"
        let report = try #require(await h.work.tick())
        #expect(report.proposed)
        #expect(h.asked.first?.hasPrefix("- Lesson 0: Suite Desk saves") == true, "the model sees the lessons and nothing else")
        #expect(h.work.memory.lessons == before, "proposed, not applied")
        #expect(h.work.memory.snapshot()?.contains("Lesson 17") == true)
        let again = JobMemory(url: h.work.memory.url)
        #expect(again.proposal == ["Suite Desk saves the amount only after Save Amount is pressed, once."], "kept across a restart")
        h.work.memory.acceptProposal()
        #expect(h.work.memory.lessons.map(\.text) == ["Suite Desk saves the amount only after Save Amount is pressed, once."])
        #expect(h.work.memory.proposal == nil && JobMemory(url: h.work.memory.url).proposal == nil)
    }

    @Test("A rewrite that is no shorter, empty, or has more lessons is thrown away; no local model, no rewrite")
    func badRewrites() async throws {
        let lessons = ["Save Amount must be pressed.", "The Files tab renames with the Rename button."]
        for bad in ["", "Sure! I tidied them.", "- Save Amount must be pressed, always, every time, in every case.\n- The Files tab renames with the Rename button.",
                    "- a\n- b\n- c"] {
            #expect(try await IdleWork.shorten(lessons, ask: { _, _ in bad }) == nil, "\(bad)")
        }
        let h = Harness()
        try Self.fill(h.work.memory)
        h.work.ask = nil
        #expect(try #require(await h.work.tick()).proposed == false)
    }

    @Test("A lesson added after a proposal makes it stale: the proposal goes, so approving cannot drop the new lesson")
    func stale() async throws {
        let h = Harness()
        try Self.fill(h.work.memory)
        h.answer = "- Suite Desk saves the amount after Save Amount."
        _ = await h.work.tick()
        #expect(h.work.memory.proposal != nil)
        h.work.memory.removeAll()
        try h.work.memory.add("The Note tab keeps one line per item.", seen: [])
        #expect(h.work.memory.proposal == nil)
        h.work.memory.acceptProposal()
        #expect(h.work.memory.lessons.map(\.text) == ["The Note tab keeps one line per item."])
    }

    @Test("If the user comes back while the model writes, the rewrite is not kept")
    func userReturns() async throws {
        let h = Harness()
        try Self.fill(h.work.memory)
        h.work.ask = { [unowned h] _, _ in h.work.idleSeconds = { 3 }; return "- shorter" }
        #expect(try #require(await h.work.tick()).proposed == false)
        #expect(h.work.memory.proposal == nil)
    }
}
