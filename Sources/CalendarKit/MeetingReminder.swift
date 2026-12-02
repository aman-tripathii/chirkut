import Foundation

/// Decides when to announce an upcoming event: once per event, `lead` before it starts. A Mac
/// that wakes just after the start still gets told, up to `grace` late.
public struct MeetingReminder: Sendable {
    /// Seconds before the start. Zero or less turns reminders off.
    public var lead: TimeInterval
    public static let grace: TimeInterval = 120
    /// The choices the Settings window offers, in minutes (0 = off).
    public static let leadChoices = [0, 1, 2, 5, 10, 15]
    public static let defaultLeadMinutes = 5

    private(set) var announced: Set<String> = []

    public init(leadMinutes: Int = defaultLeadMinutes) {
        lead = TimeInterval(leadMinutes * 60)
    }

    /// The event to announce now, if any, marking it announced. All-day events never count.
    public mutating func due(in events: [CalendarEvent], now: Date) -> CalendarEvent? {
        // Forget events that are gone so the set stays small.
        let live = Set(events.map(Self.key))
        announced.formIntersection(live)
        guard lead > 0 else { return nil }
        let candidate = events
            .filter { event in
                !event.isAllDay
                    && now >= event.start.addingTimeInterval(-lead)
                    && now < event.start.addingTimeInterval(Self.grace)
                    && now < event.end
                    && !announced.contains(Self.key(event))
            }
            .min { $0.start < $1.start }
        if let candidate { announced.insert(Self.key(candidate)) }
        return candidate
    }

    /// A moved event is a new reminder: the key includes its start.
    static func key(_ event: CalendarEvent) -> String {
        "\(event.id)@\(Int(event.start.timeIntervalSince1970))"
    }
}
