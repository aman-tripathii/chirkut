import Foundation
import Testing
@testable import CalendarKit

@Suite("Calendar events")
struct CalendarEventTests {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        c.locale = Locale(identifier: "en_US")
        return c
    }
    // Wed 2 Dec 2026, 10:00 IST
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 10))! }

    private func event(_ id: String, startIn minutes: Double, length: Double = 30, allDay: Bool = false) -> CalendarEvent {
        let start = now.addingTimeInterval(minutes * 60)
        return CalendarEvent(id: id, title: id, start: start, end: start.addingTimeInterval(length * 60), isAllDay: allDay)
    }

    @Test("Finds Meet, Zoom and Teams links and trims trailing punctuation")
    func links() {
        #expect(MeetingLink.find(in: [nil, "Join: https://meet.google.com/abc-defg-hij."])?.absoluteString
                == "https://meet.google.com/abc-defg-hij")
        #expect(MeetingLink.find(in: ["https://acme.zoom.us/j/123456789?pwd=xyz)"])?.absoluteString
                == "https://acme.zoom.us/j/123456789?pwd=xyz")
        #expect(MeetingLink.find(in: ["<https://teams.microsoft.com/l/meetup-join/19%3ameeting_x/0>"])?.host
                == "teams.microsoft.com")
    }

    @Test("Ignores ordinary links and prefers the earlier field")
    func linkOrder() {
        #expect(MeetingLink.find(in: ["Room 4B", "see https://example.com/agenda"]) == nil)
        #expect(MeetingLink.find(in: ["https://meet.google.com/aaa-bbbb-ccc", "https://zoom.us/j/1"])?.host
                == "meet.google.com")
    }

    @Test("Timing reads now, soon, later and ended")
    func timing() {
        #expect(event("a", startIn: -10).timing(at: now) == .now(minutesLeft: 20))
        #expect(event("b", startIn: 12).timing(at: now) == .soon(minutes: 12))
        #expect(event("c", startIn: 0.5).timing(at: now) == .soon(minutes: 1))
        #expect(event("d", startIn: 90).timing(at: now) == .later)
        #expect(event("e", startIn: -60).timing(at: now) == .ended)
        #expect(event("f", startIn: -600, length: 1440, allDay: true).timing(at: now) == .allDay)
    }

    @Test("Groups by day, drops ended events, keeps running multi-day events under today")
    func grouping() {
        let groups = DayGroup.group([
            event("tomorrow", startIn: 24 * 60),
            event("done", startIn: -60),
            event("running", startIn: -26 * 60, length: 27 * 60),
            event("later today", startIn: 120),
            event("friday", startIn: 2 * 24 * 60),
        ], now: now, calendar: calendar)
        #expect(groups.map(\.label) == ["Today", "Tomorrow", "Friday"])
        #expect(groups.first?.events.map(\.id) == ["running", "later today"])
    }

    @Test("All-day events lead their day")
    func allDayFirst() {
        let groups = DayGroup.group([
            event("standup", startIn: 30),
            event("holiday", startIn: -600, length: 1440, allDay: true),
        ], now: now, calendar: calendar)
        #expect(groups.first?.events.map(\.id) == ["holiday", "standup"])
    }
}
