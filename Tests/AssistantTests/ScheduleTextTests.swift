import Foundation
import Testing
@testable import Assistant

/// Slice 7.6, part 3: schedules written in a job's lines, and the chat path that saves them.
@Suite("Schedules written in a job")
@MainActor
struct ScheduleTextTests {
    func rule(_ text: String) -> JobSchedule.Rule? { ScheduleText.rule(text) }

    @Test("How often: minutes, hours, days, named weekdays, weekdays and weekends, twelve- and 24-hour times")
    func rules() {
        #expect(rule("30 minutes") == .every(minutes: 30))
        #expect(rule("every 2 hours") == .every(minutes: 120))
        #expect(rule("hour") == .every(minutes: 60))
        #expect(rule("day at 9") == .daily(hour: 9, minute: 0))
        #expect(rule("daily at 6:30 pm") == .daily(hour: 18, minute: 30))
        #expect(rule("day at 12 am") == .daily(hour: 0, minute: 0))
        #expect(rule("day at noon") == .daily(hour: 12, minute: 0))
        #expect(rule("monday at 9") == .weekly(days: [2], hour: 9, minute: 0))
        #expect(rule("fri, mon and wed at 9:30") == .weekly(days: [2, 4, 6], hour: 9, minute: 30))
        #expect(rule("mondays at 18:00") == .weekly(days: [2], hour: 18, minute: 0))
        #expect(rule("weekday at 9") == .weekly(days: [2, 3, 4, 5, 6], hour: 9, minute: 0))
        #expect(rule("weekend at 10") == .weekly(days: [1, 7], hour: 10, minute: 0))
        for bad in ["day", "day at 25", "day at 13 pm", "funday at 9", "now", "day at 9:7"] { #expect(rule(bad) == nil, "\(bad)") }
    }

    @Test("A job's schedule lines come out of its goal; the rest of the job stays")
    func parse() throws {
        let text = "job: Add up the invoices in Suite Desk\nevery: 30 minutes\nbetween: 9:00 and 6 pm\ndone when: Suite Desk shows \"4650\"\nwhen idle"
        let parsed = try #require(try ScheduleText.parse(text))
        #expect(parsed.goal == "job: Add up the invoices in Suite Desk\ndone when: Suite Desk shows \"4650\"")
        #expect(parsed.schedule == JobSchedule(rule: .every(minutes: 30), activeFrom: 540, activeUntil: 1080, idleOnly: true))
        #expect(try ScheduleText.parse("job: Add up the invoices") == nil, "no schedule lines: an ordinary job")
    }

    @Test("A schedule that cannot be read is refused with what to write instead")
    func refused() {
        #expect(throws: ScheduleText.Failure.self) { try ScheduleText.parse("job: x\nevery: sometimes") }
        #expect(throws: ScheduleText.Failure.self) { try ScheduleText.parse("job: x\nwhen idle") }
        #expect(throws: ScheduleText.Failure.self) { try ScheduleText.parse("job: x\nevery: day at 9\nbetween: 9 and 17") }
        #expect(throws: ScheduleText.Failure.unreadable("A job can run at most every 15 minutes.")) { try ScheduleText.parse("job: x\nevery: 5 minutes") }
    }

    @Test("Plain words back, Monday first")
    func describe() {
        #expect(ScheduleText.describe(JobSchedule(rule: .every(minutes: 30), activeFrom: 540, activeUntil: 1080, idleOnly: true))
                == "Every 30 minutes, 9:00 to 18:00, only while you are away")
        #expect(ScheduleText.describe(JobSchedule(rule: .every(minutes: 120))) == "Every 2 hours")
        #expect(ScheduleText.describe(JobSchedule(rule: .daily(hour: 9, minute: 5))) == "Every day at 9:05")
        #expect(ScheduleText.describe(JobSchedule(rule: .weekly(days: [2, 3, 4, 5, 6], hour: 9, minute: 0))) == "Every weekday at 9:00")
        #expect(ScheduleText.describe(JobSchedule(rule: .weekly(days: [1, 2, 6], hour: 9, minute: 0))) == "Every Monday, Friday, Sunday at 9:00")
    }

    func provider(_ backend: ScriptedBackend, schedules: ScheduleStore?) -> AgentChatProvider {
        let provider = AgentChatProvider(id: "t", displayName: "t", isOnDevice: false, tools: [], status: { .ready }) { backend }
        provider.approve = { _, _ in true }
        provider.jobs = JobStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-jobs-\(UUID().uuidString)", isDirectory: true))
        provider.schedules = schedules
        return provider
    }

    func reply(_ provider: AgentChatProvider, _ prompt: String) async throws -> String {
        var last = ""
        for try await text in provider.reply(to: prompt) { last = text }
        return last
    }

    static func store() -> ScheduleStore {
        ScheduleStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-schedules-\(UUID().uuidString)/Schedules.json"))
    }

    @Test("From the chat: saved, confirmed in words, not run now, and the list is told")
    func fromChat() async throws {
        let backend = ScriptedBackend([])
        let store = Self.store()
        let provider = provider(backend, schedules: store)
        var told = 0
        provider.onScheduled = { told += 1 }
        let text = try await reply(provider, "job: Add up the invoices in Suite Desk\nevery: weekday at 9:30")
        #expect(text.hasPrefix("Scheduled \u{201C}Add up the invoices in Suite Desk\u{201D}: Every weekday at 9:30. Next run: "))
        #expect(text.contains("will not send, delete, pay or submit"))
        #expect(text.contains("It has no \u{201C}done when:\u{201D} line"), "a schedule nobody can confirm says so")
        let checked = try await reply(provider, "job: Save the invoice total\nevery: day at 9\ndone when: Suite Desk shows \"4,650\"")
        #expect(checked.hasPrefix("Scheduled") && !checked.contains("done when:"))
        #expect(backend.seen.isEmpty, "a scheduled job does not run when it is written")
        let saved = try store.load()
        #expect(saved.count == 2 && saved[0].goal == "job: Add up the invoices in Suite Desk" && told == 2)
        #expect(saved[1].goal == "job: Save the invoice total\ndone when: Suite Desk shows \"4,650\"", "the check stays in the goal each run gets")
    }

    @Test("A scheduled run cannot schedule; a bad schedule is explained; a plain job still runs")
    func refusedFromChat() async throws {
        let store = Self.store()
        let run = provider(ScriptedBackend([]), schedules: store)
        run.scheduleOrigin = .scheduledRun
        #expect(try await reply(run, "job: Check again\nevery: hour") == "A scheduled job cannot create another schedule.")
        #expect(try store.load().isEmpty)
        let user = provider(ScriptedBackend([]), schedules: store)
        #expect(try await reply(user, "job: x\nevery: sometimes").hasPrefix("\"every: sometimes\" is not a schedule I can read."))
        let none = provider(ScriptedBackend([]), schedules: nil)
        #expect(try await reply(none, "job: x\nevery: hour") == "Scheduled jobs are not available with this brain.")
        let backend = ScriptedBackend([AgentTurn(text: "Done.", calls: [], rawAnthropic: nil, stopReason: "end_turn")])
        _ = try await reply(provider(backend, schedules: store), "job: Say done")
        #expect(backend.seen.count >= 1, "a job without schedule lines runs as before")
    }
}
