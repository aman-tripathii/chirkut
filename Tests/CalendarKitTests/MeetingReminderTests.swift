import Foundation
import Testing
@testable import CalendarKit

@Suite("Meeting reminder")
struct MeetingReminderTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func event(_ id: String, startIn minutes: Double, allDay: Bool = false) -> CalendarEvent {
        let start = now.addingTimeInterval(minutes * 60)
        return CalendarEvent(id: id, title: id, start: start, end: start.addingTimeInterval(1800), isAllDay: allDay)
    }

    @Test("Announces inside the lead window, once")
    func once() {
        var reminder = MeetingReminder(leadMinutes: 5)
        let events = [event("standup", startIn: 4)]
        #expect(reminder.due(in: events, now: now)?.id == "standup")
        #expect(reminder.due(in: events, now: now.addingTimeInterval(30)) == nil)
    }

    @Test("Waits until the lead window opens")
    func tooEarly() {
        var reminder = MeetingReminder(leadMinutes: 5)
        #expect(reminder.due(in: [event("later", startIn: 6)], now: now) == nil)
        #expect(reminder.due(in: [event("later", startIn: 6)], now: now.addingTimeInterval(61))?.id == "later")
    }

    @Test("Still announces just after the start, not long after")
    func grace() {
        var reminder = MeetingReminder(leadMinutes: 5)
        #expect(reminder.due(in: [event("woke", startIn: -1)], now: now)?.id == "woke")
        #expect(reminder.due(in: [event("missed", startIn: -3)], now: now) == nil)
    }

    @Test("Skips all-day events, and off means off")
    func skips() {
        var reminder = MeetingReminder(leadMinutes: 5)
        #expect(reminder.due(in: [event("holiday", startIn: 2, allDay: true)], now: now) == nil)
        var off = MeetingReminder(leadMinutes: 0)
        #expect(off.due(in: [event("standup", startIn: 2)], now: now) == nil)
    }

    @Test("A moved event is announced again; the earliest goes first")
    func movedAndOrder() {
        var reminder = MeetingReminder(leadMinutes: 10)
        #expect(reminder.due(in: [event("b", startIn: 8), event("a", startIn: 3)], now: now)?.id == "a")
        #expect(reminder.due(in: [event("b", startIn: 8), event("a", startIn: 3)], now: now)?.id == "b")
        #expect(reminder.due(in: [event("a", startIn: 6)], now: now)?.id == "a", "rescheduled to a new start")
    }
}
