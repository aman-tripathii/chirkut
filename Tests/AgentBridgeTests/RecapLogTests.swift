import Foundation
import Testing
@testable import AgentBridge

@Suite("Weekly recap")
struct RecapLogTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar
    }
    /// December 2026: the 7th is a Monday.
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
    private func event(_ name: String, _ session: String = "a", tool: String? = nil, input: JSONValue? = nil) -> HookEnvelope {
        HookEnvelope(sessionID: session, hookEventName: name, toolName: tool, toolInput: input)
    }

    @Test("Working time adds up between events; idle time and long silences do not")
    func time() {
        var log = RecapLog()
        log.record(event("UserPromptSubmit"), wasWorking: false, at: at(7, 10), calendar: calendar)
        log.record(event("PostToolUse"), wasWorking: true, at: at(7, 10, 4), calendar: calendar)
        log.record(event("Stop"), wasWorking: true, at: at(7, 10, 6), calendar: calendar)
        log.record(event("UserPromptSubmit"), wasWorking: false, at: at(7, 12), calendar: calendar)
        #expect(log.week(of: at(7, 13), calendar: calendar).seconds == 360)
        log.record(event("Stop"), wasWorking: true, at: at(7, 18), calendar: calendar)
        #expect(log.week(of: at(7, 19), calendar: calendar).seconds == 960, "six silent hours count as ten minutes")
    }

    @Test("A session over two days counts once; weeks start on Monday")
    func weeks() {
        var log = RecapLog()
        log.record(event("UserPromptSubmit", "old"), wasWorking: false, at: at(6, 23), calendar: calendar)
        for day in [7, 8] { log.record(event("UserPromptSubmit"), wasWorking: false, at: at(day, 9), calendar: calendar) }
        let this = log.week(of: at(13, 23), calendar: calendar), last = log.week(of: at(13, 23), ago: 1, calendar: calendar)
        #expect(this.sessions == 1 && this.prompts == 2 && this.start == at(7, 0))
        #expect(this.days.map(\.prompts) == [1, 1, 0, 0, 0, 0, 0])
        #expect(last.prompts == 1 && last.days[6].prompts == 1)
    }

    @Test("Edits count lines, answers count both ways, and it survives storage")
    func counts() throws {
        var log = RecapLog()
        let edit = JSONValue.object(["file_path": .string("/p/a"), "old_string": .string("one\ntwo"), "new_string": .string("one\n2\n3")])
        log.record(event("PostToolUse", tool: "Edit", input: edit), wasWorking: false, at: at(7, 9), calendar: calendar)
        log.recordAnswer(allowed: true, count: 3, at: at(7, 9), calendar: calendar)
        log.recordAnswer(allowed: false, at: at(7, 9), calendar: calendar)
        let week = try JSONDecoder().decode(RecapLog.self, from: JSONEncoder().encode(log)).week(of: at(7, 10), calendar: calendar)
        #expect(week.added == 2 && week.removed == 1)
        #expect(week.allowed == 3 && week.denied == 1)
    }

    @Test("Old days are dropped")
    func trims() {
        var log = RecapLog()
        for day in 0..<60 {
            log.record(event("UserPromptSubmit"), wasWorking: false, at: at(1, 9).addingTimeInterval(Double(day) * 86400), calendar: calendar)
        }
        #expect(log.days.count == RecapLog.keepDays)
        #expect(log.days["2026-12-01"] == nil)
    }
}
