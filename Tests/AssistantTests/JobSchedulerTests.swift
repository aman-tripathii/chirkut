import Foundation
import Testing
@testable import Assistant

/// Slice 7.6, part 2: the scheduler with a fake clock and a fake run, and the provider's side of a scheduled run.
@Suite("The job scheduler")
@MainActor
struct JobSchedulerTests {
    static let calendar = JobScheduleTests.calendar
    static func at(_ hour: Int, _ minute: Int = 0, day: Int = 18) -> Date { JobScheduleTests.at(hour, minute, day: day) }

    /// A scheduler over a fresh folder, its clock at `now`, recording every run and every word told.
    @MainActor
    final class Harness {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-schedules-\(UUID().uuidString)", isDirectory: true)
        let scheduler: JobScheduler
        var now: Date
        var runs: [(name: String, notes: [String], missed: Int)] = []
        var told: [(text: String, problem: Bool)] = []
        var end: RunEnd = .finished(.done, answer: "All good.")
        var newNotes: [String] = []
        var during: () -> Void = {}

        @MainActor
        init(now: Date) {
            self.now = now
            scheduler = JobScheduler(store: ScheduleStore(url: folder.appendingPathComponent("Schedules.json")), notepad: JobNotepad(folder: folder))
            scheduler.calendar = JobSchedulerTests.calendar
            scheduler.now = { [unowned self] in self.now }
            scheduler.run = { [unowned self] job, notes, missed in
                self.runs.append((job.name, notes, missed))
                self.during()
                return (self.end, JobNotepad.merge(notes, self.newNotes))
            }
            scheduler.tell = { [unowned self] _, text, problem in self.told.append((text, problem)) }
        }

        @MainActor
        func add(_ name: String, _ schedule: JobSchedule, at: Date) throws -> ScheduledJob {
            try scheduler.store.add(ScheduledJob(name: name, goal: "job: \(name)", schedule: schedule), from: .user, now: at, calendar: JobSchedulerTests.calendar)
        }

        var jobs: [ScheduledJob] { (try? scheduler.store.load()) ?? [] }
    }

    @Test("A due job runs once with its notes, is planned again, and its report is told")
    func runsWhenDue() async throws {
        let h = Harness(now: Self.at(8))
        let job = try h.add("Invoices", JobSchedule(rule: .daily(hour: 9, minute: 0)), at: Self.at(8))
        try h.scheduler.notepad.save(["INV-31 is 1,250 rupees"], for: job.id)
        await h.scheduler.tick()
        #expect(h.runs.isEmpty, "not due before 9:00")
        h.now = Self.at(9, 1)
        h.newNotes = ["INV-32 is 3,400 rupees"]
        await h.scheduler.tick()
        #expect(h.runs.count == 1 && h.runs[0].notes == ["INV-31 is 1,250 rupees"] && h.runs[0].missed == 0)
        #expect(h.scheduler.notepad.load(job.id) == ["INV-31 is 1,250 rupees", "INV-32 is 3,400 rupees"])
        #expect(h.jobs[0].nextRun == Self.at(9, day: 19) && h.jobs[0].lastRun == Self.at(9, 1))
        #expect(h.told.map(\.text) == ["Invoices: All good."] && h.told[0].problem == false)
        await h.scheduler.tick()
        #expect(h.runs.count == 1, "not again until tomorrow")
    }

    @Test("Idle-only waits for the user to step away; a busy Chirkut waits too")
    func waits() async throws {
        let h = Harness(now: Self.at(8))
        _ = try h.add("Tidy", JobSchedule(rule: .daily(hour: 9, minute: 0), idleOnly: true), at: Self.at(8))
        h.now = Self.at(9, 1)
        h.scheduler.idleSeconds = { 30 }
        await h.scheduler.tick()
        #expect(h.runs.isEmpty)
        h.scheduler.idleSeconds = { JobScheduler.idleAfter }
        h.scheduler.isBusy = { true }
        await h.scheduler.tick()
        #expect(h.runs.isEmpty)
        h.scheduler.isBusy = { false }
        await h.scheduler.tick()
        #expect(h.runs.count == 1)
    }

    @Test("Slept through: one run covering the missed ones, or a skip told once")
    func missed() async throws {
        let h = Harness(now: Self.at(8, day: 16))
        _ = try h.add("Report", JobSchedule(rule: .daily(hour: 9, minute: 0)), at: Self.at(8, day: 16))
        h.now = Self.at(10)
        await h.scheduler.tick()
        #expect(h.runs.map(\.missed) == [2], "Wednesday's and Thursday's runs fold into Friday's")
        let late = Harness(now: Self.at(8))
        _ = try late.add("Report", JobSchedule(rule: .daily(hour: 9, minute: 0)), at: Self.at(8))
        late.now = Self.at(22)
        await late.scheduler.tick()
        #expect(late.runs.isEmpty)
        #expect(late.told.count == 1 && late.told[0].problem && late.told[0].text.hasPrefix("Report missed 1 run while the Mac was asleep or in use."))
        await late.scheduler.tick()
        #expect(late.told.count == 1, "told once")
    }

    @Test("One job per tick; a job turned off while it ran stays off")
    func oneAtATime() async throws {
        let h = Harness(now: Self.at(8))
        _ = try h.add("A", JobSchedule(rule: .daily(hour: 9, minute: 0)), at: Self.at(8))
        _ = try h.add("B", JobSchedule(rule: .daily(hour: 9, minute: 0)), at: Self.at(8))
        h.now = Self.at(9, 1)
        h.during = { [unowned h] in
            var jobs = h.jobs
            jobs[0].enabled = false
            try? h.scheduler.store.save(jobs)
        }
        await h.scheduler.tick()
        #expect(h.runs.map(\.name) == ["A"])
        #expect(h.jobs[0].enabled == false && h.jobs[0].lastRun == Self.at(9, 1))
        h.during = {}
        await h.scheduler.tick()
        #expect(h.runs.map(\.name) == ["A", "B"])
    }

    @Test("A temporary error tells nobody and tries again in five minutes")
    func retry() async throws {
        let h = Harness(now: Self.at(8))
        _ = try h.add("A", JobSchedule(rule: .daily(hour: 9, minute: 0)), at: Self.at(8))
        h.now = Self.at(9)
        h.end = .error("The model server did not start", temporary: true)
        await h.scheduler.tick()
        #expect(h.told.isEmpty && h.jobs[0].nextRun == Self.at(9, 5))
        h.now = Self.at(9, 5)
        h.end = .finished(.blocked, answer: "I need you to sign in.")
        await h.scheduler.tick()
        #expect(h.told.map(\.text) == ["A stopped and needs you. I need you to sign in."] && h.told[0].problem)
    }

    @Test("Notes: no repeats, newest kept, each one short")
    func notes() {
        #expect(JobNotepad.merge(["a", "b"], ["b", "c"]) == ["a", "b", "c"])
        #expect(JobNotepad.merge((1...20).map(String.init), []).first == "9")
        #expect(JobNotepad.merge([String(repeating: "x", count: 500)], [" "]).first?.count == JobView.noteLength)
    }

    @Test("A run is told it is unattended, what it missed, and its notes; screen capture is not offered")
    func context() {
        let text = ScheduledRun.context(notes: ["INV-31 is 1,250"], missed: 2)
        #expect(text.contains("nobody is watching") && text.contains(RunPolicy.silent))
        #expect(text.contains("2 earlier planned runs were missed") && text.contains("- INV-31 is 1,250"))
        #expect(!ScheduledRun.context(notes: [], missed: 0).contains("missed"))
        #expect(ScheduledRun.noCapture == ["look_at_window", "click_at", "read_screen_text", "read_front_window"])
    }

    @Test("Temporary: the network, a refused connection, a busy or failing server; not a client error")
    func temporary() {
        #expect(ScheduledRun.isTemporary(URLError(.notConnectedToInternet)))
        #expect(ScheduledRun.isTemporary(NSError(domain: NSPOSIXErrorDomain, code: Int(ECONNREFUSED))))
        #expect(ScheduledRun.isTemporary(ProviderError.http(status: 503, message: "busy")))
        #expect(ScheduledRun.isTemporary(ProviderError.http(status: 429, message: "slow down")))
        #expect(!ScheduledRun.isTemporary(ProviderError.http(status: 400, message: "bad")))
        #expect(!ScheduledRun.isTemporary(CocoaError(.fileReadCorruptFile)))
    }

    @Test("Through the provider: the run's context reaches the model with the request, and the job's answer and notes come back")
    func provider() async throws {
        let screen = ScreenTool("Suite Desk\nAmount: 4650")
        let backend = ScriptedBackend([AgentTurn(text: "Note: the total was 4650\nSaved 4,650. [SILENT]", calls: [], rawAnthropic: nil, stopReason: "end_turn")])
        let jobs = JobStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-jobs-\(UUID().uuidString)", isDirectory: true))
        let provider = AgentChatProvider(id: "t", displayName: "t", isOnDevice: false, tools: [screen], status: { .ready }) { backend }
        provider.approve = { _, _ in true }
        provider.jobs = jobs
        provider.screenJudge = { _, _ in true }
        provider.context = ScheduledRun.context(notes: ["the total was 4600 yesterday"], missed: 0)
        for try await _ in provider.reply(to: "job: Save the invoice total in Suite Desk") {}
        let asked = backend.seen[0].compactMap { if case .user(let text) = $0 { text } else { nil } }.last ?? ""
        #expect(asked.contains("nobody is watching") && asked.contains("- the total was 4600 yesterday"))
        #expect(provider.lastVerdict == .done)
        #expect(provider.lastAnswer?.hasPrefix("Note: the total was 4650\nSaved 4,650. [SILENT]") == true)
        let id = try #require(provider.lastJob)
        #expect(jobs.notes(for: id) == ["the total was 4650"])
    }
}
