import Foundation

/// Slice 7.6, part 3: a schedule written in a job's own lines, the way its other lines are ("done when:", "rule:").
///
///     job: Add up today's invoices in Suite Desk and save the total
///     every: weekday at 9:30
///     between: 9:00 and 18:00      (interval jobs only)
///     when idle                    (only while the user is away)
///
/// "every:" takes "30 minutes", "2 hours", "hour", "day at 9", "day at 6:30 pm", "monday at 9",
/// "mon, wed, fri at 9:30", "weekday at 9", "weekend at 10". No model reads it: a schedule must mean exactly
/// what it says.
public enum ScheduleText {
    public struct Parsed: Equatable, Sendable {
        /// The job's text without its schedule lines: what each run is given.
        public var goal: String
        public var schedule: JobSchedule
    }

    public enum Failure: Error, Equatable, LocalizedError {
        case unreadable(String)
        public var errorDescription: String? {
            switch self { case .unreadable(let why): why }
        }
    }

    static let everyLabels = ["every:", "repeat:", "schedule:"]
    static let betweenLabels = ["between:", "only between:", "active:"]
    static let idleLines = ["when idle", "only when idle", "when i am away", "only when i am away", "when i'm away", "only when i'm away"]

    /// Nil for a job with no schedule lines; a failure for one whose schedule cannot be read.
    public static func parse(_ text: String) throws -> Parsed? {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        var kept: [String] = [], every: String?, between: String?, idle = false
        for line in lines {
            let lower = line.lowercased()
            if let value = after(everyLabels, lower) { every = value }
            else if let value = after(betweenLabels, lower) { between = value }
            else if idleLines.contains(lower.trimmingCharacters(in: CharacterSet(charactersIn: ".")).trimmingCharacters(in: .whitespaces)) { idle = true }
            else { kept.append(line) }
        }
        guard every != nil || between != nil || idle else { return nil }
        guard let every else { throw Failure.unreadable("Say how often with an \"every:\" line, for example \"every: day at 9\".") }
        guard var schedule = rule(every).map({ JobSchedule(rule: $0) }) else {
            throw Failure.unreadable("\"every: \(every)\" is not a schedule I can read. Try \"every: day at 9\", \"every: monday at 9:30\" or \"every: 30 minutes\".")
        }
        if let between {
            guard case .every = schedule.rule else { throw Failure.unreadable("\"between:\" is for jobs that repeat every so many minutes or hours.") }
            let parts = between.components(separatedBy: " and ").flatMap { $0.components(separatedBy: " to ") }
            guard parts.count == 2, let from = time(parts[0]), let until = time(parts[1]) else {
                throw Failure.unreadable("Write the hours as \"between: 9:00 and 18:00\".")
            }
            schedule.activeFrom = from.hour * 60 + from.minute
            schedule.activeUntil = until.hour * 60 + until.minute
        }
        schedule.idleOnly = idle
        if let problem = schedule.problem { throw Failure.unreadable(problem) }
        return Parsed(goal: kept.filter { !$0.isEmpty }.joined(separator: "\n"), schedule: schedule)
    }

    static func after(_ labels: [String], _ line: String) -> String? {
        labels.first { line.hasPrefix($0) }.map { line.dropFirst($0.count).trimmingCharacters(in: .whitespaces) }
    }

    static let dayNames: [(names: [String], weekday: Int)] = [
        (["sunday", "sun"], 1), (["monday", "mon"], 2), (["tuesday", "tue", "tues"], 3), (["wednesday", "wed"], 4),
        (["thursday", "thu", "thur", "thurs"], 5), (["friday", "fri"], 6), (["saturday", "sat"], 7),
    ]

    static func rule(_ text: String) -> JobSchedule.Rule? {
        let text = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". ")).replacingOccurrences(of: "every ", with: "")
        if text == "hour" || text == "hourly" { return .every(minutes: 60) }
        if let match = text.firstMatch(of: /^(\d+)\s*(minutes?|mins?|hours?|hrs?)$/), let count = Int(match.1) {
            return .every(minutes: match.2.hasPrefix("h") ? count * 60 : count)
        }
        let parts = text.components(separatedBy: " at ")
        guard parts.count == 2, let at = time(parts[1]) else { return nil }
        let days = parts[0].trimmingCharacters(in: .whitespaces)
        if ["day", "daily", "everyday"].contains(days) { return .daily(hour: at.hour, minute: at.minute) }
        if ["weekday", "weekdays"].contains(days) { return .weekly(days: [2, 3, 4, 5, 6], hour: at.hour, minute: at.minute) }
        if ["weekend", "weekends"].contains(days) { return .weekly(days: [1, 7], hour: at.hour, minute: at.minute) }
        var weekdays: [Int] = []
        for word in days.split(whereSeparator: { ", ".contains($0) }).map(String.init).filter({ $0 != "and" }) {
            let singular = word.hasSuffix("s") && word.count > 4 ? String(word.dropLast()) : word
            guard let day = dayNames.first(where: { $0.names.contains(singular) }) else { return nil }
            if !weekdays.contains(day.weekday) { weekdays.append(day.weekday) }
        }
        return weekdays.isEmpty ? nil : .weekly(days: weekdays.sorted(), hour: at.hour, minute: at.minute)
    }

    /// "9", "9:30", "18:00", "6 pm", "6:30pm", "noon", "midnight".
    static func time(_ text: String) -> (hour: Int, minute: Int)? {
        let text = text.lowercased().trimmingCharacters(in: .whitespaces)
        if text == "noon" { return (12, 0) }
        if text == "midnight" { return (0, 0) }
        guard let match = text.firstMatch(of: /^(\d{1,2})(?::(\d{2}))?\s*(am|pm)?$/), var hour = Int(match.1) else { return nil }
        let minute = match.2.flatMap { Int($0) } ?? 0
        if let half = match.3 {
            guard (1...12).contains(hour) else { return nil }
            hour = hour % 12 + (half == "pm" ? 12 : 0)
        }
        guard (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        return (hour, minute)
    }

    /// The schedule in plain words, for the confirmation and the Settings list.
    public static func describe(_ schedule: JobSchedule) -> String {
        func clock(_ hour: Int, _ minute: Int) -> String { String(format: "%d:%02d", hour, minute) }
        var text: String
        switch schedule.rule {
        case .every(let minutes):
            text = minutes % 60 == 0 ? (minutes == 60 ? "Every hour" : "Every \(minutes / 60) hours") : "Every \(minutes) minutes"
            if let from = schedule.activeFrom, let until = schedule.activeUntil {
                text += ", \(clock(from / 60, from % 60)) to \(clock(until / 60, until % 60))"
            }
        case .daily(let hour, let minute):
            text = "Every day at \(clock(hour, minute))"
        case .weekly(let days, let hour, let minute):
            let names: String
            switch Set(days) {
            case [2, 3, 4, 5, 6]: names = "weekday"
            case [1, 7]: names = "Saturday and Sunday"
            default:
                // Fixed English, like the rest of the sentence: Calendar's symbols follow the machine ("Sun" on one).
                let symbols = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
                let order = days.sorted { ($0 + 5) % 7 < ($1 + 5) % 7 }   // Monday first
                names = order.map { symbols[$0 - 1] }.joined(separator: ", ")
            }
            text = "Every \(names) at \(clock(hour, minute))"
        }
        if schedule.idleOnly { text += ", only while you are away" }
        return text
    }

    /// A short name for a scheduled job: its outcome's first line.
    public static func name(for goal: String) -> String {
        GoalContract.parse(goal)?.headline ?? String(goal.prefix(60))
    }
}
