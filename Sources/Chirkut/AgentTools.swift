import Assistant
import CalendarKit
import Foundation

/// The calendar as an assistant tool: read only, from the store the Calendar tab already uses.
@MainActor
final class CalendarTool: AgentTool {
    let spec = ToolSpec(name: "calendar_events",
                        description: "Upcoming calendar events (title, time, place, call link).",
                        parameters: [ToolParameter("days", .integer, "How many days ahead (default 1, at most 7)", required: false)])
    private let store: CalendarStore

    init(store: CalendarStore) { self.store = store }

    func run(_ arguments: [String: Any]) async throws -> String {
        guard store.access == .granted else {
            throw ToolFailure("Calendar access is not allowed yet: open the island's Calendar tab and allow it.")
        }
        store.reload()
        let days = min(max((arguments["days"] as? Int) ?? 1, 1), 7)
        let end = Calendar.current.date(byAdding: .day, value: days, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        let events = store.events.filter { $0.end > Date() && $0.start < end }
        guard !events.isEmpty else { return "No events in the next \(days) day(s)." }
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE d MMM, HH:mm"
        return events.map { event in
            var line = event.isAllDay ? "\(formatter.string(from: event.start).prefix(10)) all day: \(event.title)"
                                      : "\(formatter.string(from: event.start)) to \(DateFormatter.localizedString(from: event.end, dateStyle: .none, timeStyle: .short)): \(event.title)"
            if let place = event.location { line += " (at \(place))" }
            if let link = event.joinURL { line += " [call link]" }
            return line
        }.joined(separator: "\n")
    }
}
