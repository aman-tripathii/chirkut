import Foundation
import Testing
@testable import NotchShell

@Suite("Reminders while an agent waits")
struct WaitReminderTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)
    private func item(_ status: IslandItem.Status = .needsYou, since: Date? = nil) -> IslandItem {
        IslandItem(id: "a", title: "a", detail: nil, status: status, since: since ?? start)
    }

    @Test("Reminds at two and five minutes, then stops")
    func twice() {
        var reminder = WaitReminder()
        #expect(reminder.next([item()]) == start + 120)
        #expect(reminder.due([item()], at: start + 119).isEmpty)
        #expect(reminder.due([item()], at: start + 120).count == 1)
        #expect(reminder.due([item()], at: start + 121).isEmpty)
        #expect(reminder.next([item()]) == start + 300)
        #expect(reminder.due([item()], at: start + 301).count == 1)
        #expect(reminder.next([item()]) == nil)
        #expect(reminder.due([item()], at: start + 9000).isEmpty)
    }

    @Test("Answered: no reminder; a new wait starts over; waking late gives one, not two")
    func restarts() {
        var reminder = WaitReminder()
        #expect(reminder.due([item(.working)], at: start + 500).isEmpty)
        #expect(reminder.due([item()], at: start + 5000).count == 1)
        #expect(reminder.due([item()], at: start + 5001).isEmpty)
        let again = item(since: start + 6000)
        #expect(reminder.due([again], at: start + 6010).isEmpty)
        #expect(reminder.due([again], at: start + 6120).count == 1)
    }
}
