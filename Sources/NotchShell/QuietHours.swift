import Foundation

/// When Chirkut stays quiet: for a while after the user asks, and between two times every day.
/// Pure logic; the app stores it.
public struct QuietHours: Codable, Equatable, Sendable {
    /// Quiet until then, from "Quiet for 1 hour".
    public var until: Date?
    public var scheduled = false
    /// Minutes after midnight. `from` later than `to` runs through midnight.
    public var from = 22 * 60
    public var to = 8 * 60
    /// The schedule is skipped until then, from ending quiet during it.
    public var skipUntil: Date?

    public init() {}

    public func isQuiet(at now: Date, calendar: Calendar = .current) -> Bool {
        if let until, now < until { return true }
        if let skipUntil, now < skipUntil { return false }
        return inSchedule(now, calendar)
    }

    private func inSchedule(_ now: Date, _ calendar: Calendar) -> Bool {
        guard scheduled, from != to else { return false }
        let parts = calendar.dateComponents([.hour, .minute], from: now)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        return from < to ? (from..<to).contains(minute) : minute >= from || minute < to
    }

    /// Quiet for an hour, or, when already quiet, over: during the schedule, until its next start.
    public mutating func toggle(at now: Date, calendar: Calendar = .current) {
        if isQuiet(at: now, calendar: calendar) {
            until = nil
            if inSchedule(now, calendar) {
                skipUntil = calendar.nextDate(after: now, matching: DateComponents(hour: to / 60, minute: to % 60), matchingPolicy: .nextTime)
            }
        } else {
            until = now.addingTimeInterval(3600)
        }
    }
}
