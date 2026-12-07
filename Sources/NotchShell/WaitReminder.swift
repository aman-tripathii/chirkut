import Foundation

/// Decides when to remind the user about an agent that still waits for them: two minutes after it
/// began waiting and again at five, then never again for that wait. Pure logic, no clock.
public struct WaitReminder: Sendable {
    public static let delays: [TimeInterval] = [120, 300]

    /// Reminders already given, per item, for the wait that began at `since`.
    private var given: [String: (since: Date, count: Int)] = [:]

    public init() {}

    private func count(_ item: IslandItem) -> Int {
        given[item.id].flatMap { $0.since == item.since ? $0.count : nil } ?? 0
    }

    /// The items due a reminder at `now`; each is then marked as reminded.
    public mutating func due(_ items: [IslandItem], at now: Date) -> [IslandItem] {
        let waiting = items.filter { $0.status == .needsYou }
        given = given.filter { id, _ in waiting.contains { $0.id == id } }
        return waiting.filter { item in
            // After sleep several may have passed at once: that is one reminder.
            let passed = Self.delays.filter { now.timeIntervalSince(item.since) >= $0 }.count
            guard passed > count(item) else { return false }
            given[item.id] = (item.since, passed)
            return true
        }
    }

    /// When to look again, or nil while nothing has a reminder left.
    public func next(_ items: [IslandItem]) -> Date? {
        items.filter { $0.status == .needsYou }.compactMap { item in
            let count = count(item)
            return count < Self.delays.count ? item.since.addingTimeInterval(Self.delays[count]) : nil
        }.min()
    }
}
