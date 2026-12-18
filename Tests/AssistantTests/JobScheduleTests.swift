import Foundation
import Testing
@testable import Assistant

/// Slice 7.6's rules, on a fixed calendar so the answers do not depend on the machine's time zone.
@Suite("Scheduled jobs")
struct JobScheduleTests {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar
    }()

    /// 2026-12-18 (a Friday) at a time of day, in the test calendar.
    static func at(_ hour: Int, _ minute: Int = 0, day: Int = 18) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    @Test("Bad schedules are refused with a reason")
    func problems() {
        #expect(JobSchedule(rule: .every(minutes: 5)).problem == "A job can run at most every 15 minutes.")
        #expect(JobSchedule(rule: .daily(hour: 24, minute: 0)).problem == "That is not a time of day.")
        #expect(JobSchedule(rule: .weekly(days: [], hour: 9, minute: 0)).problem == "Choose at least one day of the week.")
        #expect(JobSchedule(rule: .weekly(days: [8], hour: 9, minute: 0)).problem != nil)
        #expect(JobSchedule(rule: .every(minutes: 60), activeFrom: 540, activeUntil: nil).problem != nil)
        #expect(JobSchedule(rule: .every(minutes: 60), activeFrom: 540, activeUntil: 540).problem != nil)
        #expect(JobSchedule(rule: .every(minutes: 60), activeFrom: 540, activeUntil: 1080).problem == nil)
        #expect(JobSchedule(rule: .weekly(days: [2, 6], hour: 9, minute: 30)).problem == nil)
    }

    @Test("Next runs: daily, weekly, and an interval held to its active hours, across midnight too")
    func next() {
        let c = Self.calendar
        #expect(JobSchedule(rule: .daily(hour: 9, minute: 0)).next(after: Self.at(8), calendar: c) == Self.at(9))
        #expect(JobSchedule(rule: .daily(hour: 9, minute: 0)).next(after: Self.at(9), calendar: c) == Self.at(9, day: 19))
        // Friday the 18th: the next Monday (2) is the 21st, the next Friday (6) a week on.
        #expect(JobSchedule(rule: .weekly(days: [2, 6], hour: 9, minute: 0)).next(after: Self.at(10), calendar: c) == Self.at(9, day: 21))
        let office = JobSchedule(rule: .every(minutes: 60), activeFrom: 9 * 60, activeUntil: 18 * 60)
        #expect(office.next(after: Self.at(10), calendar: c) == Self.at(11))
        #expect(office.next(after: Self.at(17, 30), calendar: c) == Self.at(9, day: 19), "past 18:00 waits for the window to open")
        let night = JobSchedule(rule: .every(minutes: 30), activeFrom: 22 * 60, activeUntil: 6 * 60)
        #expect(night.isActive(at: Self.at(23), calendar: c) && night.isActive(at: Self.at(5), calendar: c) && !night.isActive(at: Self.at(12), calendar: c))
        #expect(night.next(after: Self.at(12), calendar: c) == Self.at(22))
        // Active hours bind intervals only: a daily time already says when.
        #expect(JobSchedule(rule: .daily(hour: 23, minute: 0), activeFrom: 540, activeUntil: 1080).next(after: Self.at(10), calendar: c) == Self.at(23))
    }

    @Test("Missed while asleep: one run on wake if recent enough, else skipped and counted")
    func missed() {
        let c = Self.calendar
        let daily = JobSchedule(rule: .daily(hour: 9, minute: 0))
        #expect(daily.due(planned: Self.at(9), now: Self.at(8), calendar: c) == .wait(until: Self.at(9)))
        #expect(daily.due(planned: Self.at(9), now: Self.at(9, 2), calendar: c) == .run(missed: 0, next: Self.at(9, day: 19)))
        // Asleep from Wednesday to Friday 11:00: Wednesday's and Thursday's runs fold into one run now.
        #expect(daily.due(planned: Self.at(9, day: 16), now: Self.at(11), calendar: c) == .run(missed: 2, next: Self.at(9, day: 19)))
        // Woke at 22:00, thirteen hours after 9:00: too late for today's report.
        #expect(daily.due(planned: Self.at(9), now: Self.at(22), calendar: c) == .skip(missed: 1, next: Self.at(9, day: 19)))
        let hourly = JobSchedule(rule: .every(minutes: 60))
        // Slept 9:00 to 13:30: four planned runs, the latest at 13:00 is within the hour, so one run now.
        #expect(hourly.due(planned: Self.at(10), now: Self.at(13, 30), calendar: c) == .run(missed: 3, next: Self.at(14, 30)))
    }

    @Test("A run never schedules a run; a bad schedule or a goal that is not a job is refused")
    func store() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = ScheduleStore(url: folder.appendingPathComponent("Schedules.json"))
        let job = ScheduledJob(name: "Morning invoices", goal: "job: Add up today's invoices in Suite Desk", schedule: JobSchedule(rule: .daily(hour: 9, minute: 0)))
        #expect(throws: ScheduleStore.Failure.fromScheduledRun) { try store.add(job, from: .scheduledRun) }
        #expect(try store.load().isEmpty)
        var fast = job
        fast.schedule = JobSchedule(rule: .every(minutes: 1))
        #expect(throws: ScheduleStore.Failure.invalid("A job can run at most every 15 minutes.")) { try store.add(fast, from: .user) }
        var chat = job
        chat.goal = "hello"
        #expect(throws: ScheduleStore.Failure.notAJob) { try store.add(chat, from: .user) }
        let added = try store.add(job, from: .user, now: Self.at(8), calendar: Self.calendar)
        #expect(added.nextRun == Self.at(9))
        #expect(try store.load() == [added])
        let mode = try FileManager.default.attributesOfItem(atPath: store.url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    static func job() -> ScheduledJob {
        ScheduledJob(name: "Invoices", goal: "job: Add up the invoices", schedule: JobSchedule(rule: .daily(hour: 9, minute: 0)))
    }

    @Test("Done is told unless silent; [SILENT] never reaches the user's text")
    func done() {
        let c = Self.calendar
        let told = RunPolicy.after(.finished(.done, answer: "The total is 4650."), job: Self.job(), now: Self.at(9, 3), calendar: c)
        #expect(told.notice == "Invoices: The total is 4650.")
        #expect(told.next == Self.at(9, day: 19) && told.job.lastRun == Self.at(9, 3))
        #expect(RunPolicy.after(.finished(.done, answer: "Nothing new. [SILENT]"), job: Self.job(), now: Self.at(9, 3), calendar: c).notice == nil)
        // Silent only when confirmed done: a run that could not be confirmed is told, token removed.
        let doubted = RunPolicy.after(.finished(.needsUser, answer: "[SILENT]"), job: Self.job(), now: Self.at(9, 3), calendar: c)
        #expect(doubted.notice == "Invoices could not confirm it is done.")
    }

    @Test("A temporary error is tried again at 5, 15 and 30 minutes, then told")
    func retries() {
        let c = Self.calendar
        var job = Self.job()
        var now = Self.at(9)
        var waits: [TimeInterval] = []
        for _ in 0..<3 {
            let outcome = RunPolicy.after(.error("The model server did not start", temporary: true), job: job, now: now, calendar: c)
            #expect(outcome.notice == nil)
            waits.append(outcome.next!.timeIntervalSince(now))
            job = outcome.job
            now = outcome.next!
        }
        #expect(waits == [300, 900, 1800])
        let last = RunPolicy.after(.error("The model server did not start", temporary: true), job: job, now: now, calendar: c)
        #expect(last.notice == "Invoices could not run: The model server did not start")
        #expect(last.job.retries == 0 && last.next == Self.at(9, day: 19))
        // A lasting error is told at once.
        #expect(RunPolicy.after(.error("Suite Desk is not installed", temporary: false), job: Self.job(), now: Self.at(9), calendar: c).notice != nil)
    }

    @Test("Repeats of one failure are one incident, reminded every six hours, and a success closes it")
    func incidents() {
        let c = Self.calendar
        var job = Self.job()
        let first = RunPolicy.after(.error("Port 18555 refused", temporary: false), job: job, now: Self.at(9), calendar: c)
        #expect(first.notice != nil)
        job = first.job
        // Same failure, another number in it, two hours on: counted, not told.
        let second = RunPolicy.after(.error("Port 18600 refused", temporary: false), job: job, now: Self.at(11), calendar: c)
        #expect(second.notice == nil && second.job.incident?.count == 2)
        job = second.job
        let third = RunPolicy.after(.error("Port 18555 refused", temporary: false), job: job, now: Self.at(15, 30), calendar: c)
        #expect(third.notice?.hasPrefix("Invoices could not run: Port 18555 refused (3 times since") == true)
        job = third.job
        // A different failure is its own incident, told at once.
        #expect(RunPolicy.after(.finished(.blocked, answer: ""), job: job, now: Self.at(16), calendar: c).notice == "Invoices stopped and needs you.")
        let fixed = RunPolicy.after(.finished(.done, answer: "Done. [SILENT]"), job: job, now: Self.at(17), calendar: c)
        #expect(fixed.notice == "Invoices works again, after failing 3 times.")
        #expect(fixed.job.incident == nil)
    }

    @Test("Unattended: what can be taken back runs, what the commit gate asks about is refused and reported")
    @MainActor
    func unattended() async {
        var refused: [String] = []
        let approve = UnattendedApproval.approver(askEvery: { false }, refused: { _, detail in refused.append(detail) })
        #expect(await approve("Ui click", "Click the tab “Inbox” in Suite Desk"))
        #expect(await approve("Ui type", "Type 4650 into the text field “Amount” in Suite Desk"))
        #expect(await approve("Ui click", "Click the button “Send” in Mail") == false)
        #expect(await approve("Run shortcut", "Run the Shortcut “Pay rent”") == false)
        #expect(await approve("Some new tool", "Anything") == false, "a tool the gate does not know is refused")
        #expect(refused.count == 3)
        let strict = UnattendedApproval.approver(askEvery: { true })
        #expect(await strict("Ui click", "Click the tab “Inbox” in Suite Desk") == false, "ask before every action means no action with nobody there")
    }
}
