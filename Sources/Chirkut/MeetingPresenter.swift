import AppKit
import CalendarKit
import Foundation
import NotchShell

/// Peeks the island a few minutes before a meeting, with Join when the event has a call link.
@MainActor
final class MeetingPresenter {
    nonisolated static let leadKey = "calendar.reminderLeadMinutes"
    static let joinAction = "join"
    static let openAction = "open"

    private let calendar: CalendarStore
    private let notch: NotchController
    private let attention: AttentionPresenter
    private var reminder = MeetingReminder()
    private var joinLinks: [String: URL] = [:]
    private var task: Task<Void, Never>?

    init(calendar: CalendarStore, notch: NotchController, attention: AttentionPresenter) {
        self.calendar = calendar
        self.notch = notch
        self.attention = attention
        UserDefaults.standard.register(defaults: [Self.leadKey: MeetingReminder.defaultLeadMinutes])
    }

    func start() {
        task = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                // Re-read EventKit every 10 minutes so the 7-day window follows the clock; edits
                // arrive sooner through the store's change notification.
                if tick % 30 == 0 { self?.calendar.reload() }
                self?.check()
                tick += 1
                try? await Task.sleep(for: .seconds(20))
            }
        }
    }

    func stop() { task?.cancel() }

    private func check(now: Date = Date()) {
        guard calendar.access == .granted else { return }
        reminder.lead = TimeInterval(UserDefaults.standard.integer(forKey: Self.leadKey) * 60)
        guard let event = reminder.due(in: calendar.events, now: now) else { return }
        let banner = Self.banner(for: event, now: now)
        joinLinks = event.joinURL.map { [banner.id: $0] } ?? [:]
        notch.showBanner(banner)
        attention.meetingSoon()
    }

    /// What happened on a banner button; returns false for banners this presenter does not own.
    @discardableResult
    func handle(bannerID: String, actionID: String) -> Bool {
        guard bannerID.hasPrefix("meeting-") else { return false }
        switch actionID {
        case Self.joinAction:
            if let url = joinLinks[bannerID] { NSWorkspace.shared.open(url) }
        case Self.openAction:
            notch.open(tab: .calendar)
        default:
            break
        }
        return true
    }

    static func banner(for event: CalendarEvent, now: Date) -> IslandBanner {
        let started = now >= event.start
        let when: String
        switch event.timing(at: now) {
        case .soon(let minutes): when = "In \(minutes) min"
        default: when = "Starting now"
        }
        let place = event.location.map { " · \($0)" } ?? ""
        var actions: [IslandBanner.Action] = [.init(id: openAction, label: "Calendar")]
        if event.joinURL != nil {
            actions.append(.init(id: joinAction, label: "Join", symbol: "video.fill", isPrimary: true))
        }
        return IslandBanner(
            id: "meeting-\(event.id)",
            symbol: "calendar",
            title: event.title,
            subtitle: when + place,
            tint: started ? .now : .soon,
            actions: actions,
            until: min(event.start.addingTimeInterval(MeetingReminder.grace), event.end)
        )
    }
}
