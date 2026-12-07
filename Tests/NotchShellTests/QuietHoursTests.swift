import Foundation
import Testing
@testable import NotchShell

@Suite("Quiet hours")
@MainActor
struct QuietHoursTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar
    }
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    @Test("A night schedule runs through midnight; a day one does not")
    func schedule() {
        var quiet = QuietHours()
        #expect(!quiet.isQuiet(at: at(7, 23), calendar: calendar), "off until chosen")
        quiet.scheduled = true
        #expect(quiet.isQuiet(at: at(7, 22), calendar: calendar))
        #expect(quiet.isQuiet(at: at(8, 7, 59), calendar: calendar))
        #expect(!quiet.isQuiet(at: at(8, 8), calendar: calendar))
        quiet.from = 9 * 60; quiet.to = 17 * 60
        #expect(quiet.isQuiet(at: at(8, 12), calendar: calendar) && !quiet.isQuiet(at: at(8, 23), calendar: calendar))
        quiet.to = quiet.from
        #expect(!quiet.isQuiet(at: at(8, 9), calendar: calendar))
    }

    @Test("Asked for, it lasts an hour; ended early, it is over at once")
    func hour() {
        var quiet = QuietHours()
        quiet.toggle(at: at(7, 14), calendar: calendar)
        #expect(quiet.isQuiet(at: at(7, 14, 59), calendar: calendar) && !quiet.isQuiet(at: at(7, 15), calendar: calendar))
        quiet.toggle(at: at(7, 14, 10), calendar: calendar)
        #expect(!quiet.isQuiet(at: at(7, 14, 11), calendar: calendar))
    }

    @Test("Ending a scheduled night skips only that night")
    func skip() {
        var quiet = QuietHours()
        quiet.scheduled = true
        quiet.toggle(at: at(7, 23), calendar: calendar)
        #expect(!quiet.isQuiet(at: at(8, 2), calendar: calendar))
        #expect(quiet.isQuiet(at: at(8, 22), calendar: calendar))
    }

    @Test("While quiet a card waits without opening the island; the user can still open it")
    func island() {
        let controller = NotchController()
        controller.isQuiet = { true }
        controller.setPrompts([IslandPrompt(id: "p", title: "t", headline: "Run command", body: "ls", actions: [])])
        #expect(controller.state.mode == .resting && controller.state.prompts.count == 1)
        controller.revealWaiting()
        #expect(controller.state.mode == .expanded)
    }

    @Test("A muted project's card waits without opening the island; another project's opens it")
    func mutedCard() {
        let controller = NotchController()
        var muted = IslandPrompt(id: "m", title: "t", headline: "Run command", body: "ls", actions: [])
        muted.muted = true
        controller.setPrompts([muted])
        #expect(controller.state.mode == .resting && controller.state.prompts.count == 1)
        controller.setPrompts([muted, IslandPrompt(id: "n", title: "t", headline: "Run command", body: "ls", actions: [])])
        #expect(controller.state.mode == .expanded)
    }
}
