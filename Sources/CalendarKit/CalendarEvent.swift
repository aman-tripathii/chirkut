import Foundation

/// One upcoming event, copied out of EventKit so the UI never holds EventKit objects.
public struct CalendarEvent: Identifiable, Equatable, Sendable {
    public struct RGB: Equatable, Sendable {
        public let red: Double, green: Double, blue: Double
        public init(red: Double, green: Double, blue: Double) {
            self.red = red; self.green = green; self.blue = blue
        }
    }

    public let id: String
    public let title: String
    public let start: Date
    public let end: Date
    public let isAllDay: Bool
    public let location: String?
    public let calendarTitle: String
    public let color: RGB
    /// A video-call link found in the event's URL, location or notes.
    public let joinURL: URL?

    public init(id: String, title: String, start: Date, end: Date, isAllDay: Bool = false,
                location: String? = nil, calendarTitle: String = "", color: RGB = .init(red: 0.5, green: 0.5, blue: 0.5),
                joinURL: URL? = nil) {
        self.id = id; self.title = title; self.start = start; self.end = end; self.isAllDay = isAllDay
        self.location = location; self.calendarTitle = calendarTitle; self.color = color; self.joinURL = joinURL
    }

    /// Where the event stands at `now`, for the row's time label and the Join button's colour.
    public enum Timing: Equatable, Sendable {
        case allDay
        /// In progress; minutes until it ends.
        case now(minutesLeft: Int)
        /// Starts within the hour; minutes until it starts.
        case soon(minutes: Int)
        case later
        case ended
    }

    public func timing(at now: Date) -> Timing {
        if now >= end { return .ended }
        if isAllDay { return .allDay }
        if now >= start { return .now(minutesLeft: Self.minutes(from: now, to: end)) }
        let until = Self.minutes(from: now, to: start)
        return until <= 60 ? .soon(minutes: until) : .later
    }

    /// Whole minutes, rounded up so "starts in 30 s" reads "in 1 min", never "in 0 min".
    static func minutes(from: Date, to: Date) -> Int {
        max(1, Int((to.timeIntervalSince(from) / 60).rounded(.up)))
    }
}

/// Finds the video-call link in an event. Checks the fields in the order given (URL first).
public enum MeetingLink {
    static let patterns = [
        #"https://([\w-]+\.)*zoom\.us/(j|my|w|s)/[^\s<>"']+"#,
        #"https://meet\.google\.com/[a-z]{3}-[a-z]{4}-[a-z]{3}"#,
        #"https://teams\.microsoft\.com/l/meetup-join/[^\s<>"']+"#,
        #"https://teams\.live\.com/meet/[^\s<>"']+"#,
        #"https://([\w-]+\.)*webex\.com/[^\s<>"']+"#,
        #"https://facetime\.apple\.com/join[^\s<>"']+"#,
    ]
    static let regexes = patterns.compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    public static func find(in fields: [String?]) -> URL? {
        for case let text? in fields {
            let range = NSRange(text.startIndex..., in: text)
            for regex in regexes {
                guard let match = regex.firstMatch(in: text, range: range),
                      let swiftRange = Range(match.range, in: text) else { continue }
                // Notes often end a link with punctuation that is not part of it.
                let link = String(text[swiftRange]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:)]}>"))
                if let url = URL(string: link) { return url }
            }
        }
        return nil
    }
}

/// Events grouped by day for the list: "Today", "Tomorrow", then weekday names.
public struct DayGroup: Equatable, Sendable, Identifiable {
    public let day: Date
    public let label: String
    public let events: [CalendarEvent]
    public var id: Date { day }

    /// Drops ended events. An event that began on an earlier day and is still running counts
    /// under today.
    public static func group(_ events: [CalendarEvent], now: Date, calendar: Calendar = .current) -> [DayGroup] {
        let today = calendar.startOfDay(for: now)
        let live = events.filter { $0.end > now }.sorted { ($0.isAllDay ? 0 : 1, $0.start) < ($1.isAllDay ? 0 : 1, $1.start) }
        var order: [Date] = []
        var byDay: [Date: [CalendarEvent]] = [:]
        for event in live {
            let day = max(today, calendar.startOfDay(for: event.start))
            if byDay[day] == nil { order.append(day) }
            byDay[day, default: []].append(event)
        }
        return order.sorted().map { day in
            DayGroup(day: day, label: label(for: day, today: today, calendar: calendar), events: byDay[day] ?? [])
        }
    }

    static func label(for day: Date, today: Date, calendar: Calendar) -> String {
        let offset = calendar.dateComponents([.day], from: today, to: day).day ?? 0
        switch offset {
        case 0: return "Today"
        case 1: return "Tomorrow"
        default: return calendar.weekdaySymbols[calendar.component(.weekday, from: day) - 1]
        }
    }
}
