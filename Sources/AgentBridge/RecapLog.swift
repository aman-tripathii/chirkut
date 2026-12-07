import Foundation

/// Daily totals of the work done with coding agents, for the weekly recap. Counts only: no
/// prompts, commands, file names or project names. Pure logic; the app stores it on this Mac.
public struct RecapLog: Codable, Equatable, Sendable {
    public struct Day: Codable, Equatable, Sendable {
        /// Time at least one agent was working. Two at once count once.
        public var seconds: Double = 0
        /// Session ids, so one that runs over several days counts once in a week.
        public var sessions: Set<String> = []
        public var prompts = 0
        public var added = 0
        public var removed = 0
        public var allowed = 0
        public var denied = 0
        public init() {}
    }

    /// One week, Monday first.
    public struct Week: Equatable, Sendable {
        public let start: Date
        public let days: [Day]

        public init(start: Date, days: [Day]) {
            self.start = start
            self.days = days
        }

        public var seconds: Double { days.reduce(0) { $0 + $1.seconds } }
        public var sessions: Int { days.reduce(into: Set<String>()) { $0.formUnion($1.sessions) }.count }
        public var prompts: Int { days.reduce(0) { $0 + $1.prompts } }
        public var added: Int { days.reduce(0) { $0 + $1.added } }
        public var removed: Int { days.reduce(0) { $0 + $1.removed } }
        public var allowed: Int { days.reduce(0) { $0 + $1.allowed } }
        public var denied: Int { days.reduce(0) { $0 + $1.denied } }
        public var isEmpty: Bool { prompts == 0 && seconds == 0 }
    }

    /// A silence longer than this between two events counts only this much: a session interrupted
    /// in its terminal can look busy for hours.
    static let longestGap: TimeInterval = 600
    static let keepDays = 35

    /// By day, "2026-12-07".
    public private(set) var days: [String: Day] = [:]
    private var lastEvent: Date?

    public init() {}

    /// Counts one event. `wasWorking`: an agent was working just before it.
    public mutating func record(_ event: HookEnvelope, wasWorking: Bool, at now: Date, calendar: Calendar = .current) {
        let key = Self.key(now, calendar)
        var day = days[key] ?? Day()
        if wasWorking, let lastEvent, now > lastEvent { day.seconds += min(now.timeIntervalSince(lastEvent), Self.longestGap) }
        lastEvent = now
        switch event.hookEventName {
        case "UserPromptSubmit":
            day.prompts += 1
            day.sessions.insert(event.sessionID)
        case "PostToolUse":
            if let diff = LineDiff.from(toolName: event.toolName, input: event.toolInput) {
                day.added += diff.added
                day.removed += diff.removed
            }
        default:
            break
        }
        guard day != Day() else { return }
        days[key] = day
        if days.count > Self.keepDays { days[days.keys.min() ?? ""] = nil }
    }

    /// Counts answers given in the notch.
    public mutating func recordAnswer(allowed: Bool, count: Int = 1, at now: Date, calendar: Calendar = .current) {
        guard count > 0 else { return }
        if allowed { days[Self.key(now, calendar), default: Day()].allowed += count }
        else { days[Self.key(now, calendar), default: Day()].denied += count }
    }

    /// The week holding `date`, or one `ago` weeks before it.
    public func week(of date: Date, ago: Int = 0, calendar: Calendar = .current) -> Week {
        var calendar = calendar
        calendar.firstWeekday = 2
        let this = calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date
        let start = calendar.date(byAdding: .day, value: -7 * ago, to: this) ?? this
        return Week(start: start, days: (0..<7).map { offset in
            calendar.date(byAdding: .day, value: offset, to: start).flatMap { days[Self.key($0, calendar)] } ?? Day()
        })
    }

    public static func key(_ date: Date, _ calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
