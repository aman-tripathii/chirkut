import AppKit
import EventKit
import Foundation
import Observation

/// Reads upcoming events through EventKit. Read only: Chirkut never creates or edits events.
@MainActor
@Observable
public final class CalendarStore {
    public enum Access: Equatable, Sendable {
        case notDetermined
        case granted
        /// Denied, restricted, or write-only (which cannot read).
        case denied
        /// This build has no Calendar usage string, so asking would crash the app. The packaged
        /// app has one; a bare debug binary needs the embedded plist (see Package.swift).
        case unavailable
    }

    public private(set) var access: Access
    public private(set) var events: [CalendarEvent] = []

    /// How far ahead the tab looks.
    public static let daysAhead = 7
    static let maxEvents = 40
    static let usageKey = "NSCalendarsFullAccessUsageDescription"

    private let store = EKEventStore()
    private var observing = false

    public init() {
        access = Self.currentAccess()
        if access == .granted { start() }
    }

    static var canAsk: Bool { Bundle.main.object(forInfoDictionaryKey: usageKey) != nil }

    static func currentAccess() -> Access {
        guard canAsk else { return .unavailable }
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: return .granted
        case .notDetermined: return .notDetermined
        default: return .denied
        }
    }

    /// Shows macOS's Calendar prompt once; afterwards the answer lives in System Settings.
    public func requestAccess() {
        guard Self.canAsk else { access = .unavailable; return }
        store.requestFullAccessToEvents { [weak self] granted, _ in
            Task { @MainActor in
                guard let self else { return }
                self.access = granted ? .granted : .denied
                if granted { self.start() }
            }
        }
    }

    /// Whether a Google account's calendars are on this Mac (added in Internet Accounts).
    public var hasGoogle: Bool {
        access == .granted && store.sources.contains { $0.title.localizedCaseInsensitiveContains("google")
            || $0.title.localizedCaseInsensitiveContains("gmail") }
    }

    /// Opens System Settings › Internet Accounts, where a Google account adds its calendars to
    /// the Mac (and so to Chirkut) with Google's own sign-in; Chirkut never sees the password.
    public func openInternetAccounts() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Opens System Settings at Privacy > Calendars, for when access was turned down.
    public func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }

    public func reload(now: Date = Date()) {
        access = Self.currentAccess()
        guard access == .granted else { events = []; return }
        let calendar = Calendar.current
        let end = calendar.date(byAdding: .day, value: Self.daysAhead, to: calendar.startOfDay(for: now)) ?? now
        let predicate = store.predicateForEvents(withStart: now, end: end, calendars: nil)
        events = store.events(matching: predicate)
            .filter { !Self.declinedByMe($0) }
            .sorted { $0.startDate < $1.startDate }
            .prefix(Self.maxEvents)
            .map(Self.copy)
    }

    private func start() {
        reload()
        guard !observing else { return }
        observing = true
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    static func declinedByMe(_ event: EKEvent) -> Bool {
        event.attendees?.first(where: \.isCurrentUser)?.participantStatus == .declined
    }

    static func copy(_ event: EKEvent) -> CalendarEvent {
        let rgb = event.calendar.flatMap { NSColor(cgColor: $0.cgColor)?.usingColorSpace(.sRGB) }
        return CalendarEvent(
            id: event.eventIdentifier ?? UUID().uuidString,
            title: event.title?.isEmpty == false ? event.title : "Untitled",
            start: event.startDate,
            end: event.endDate,
            isAllDay: event.isAllDay,
            location: event.location?.isEmpty == false ? event.location : nil,
            calendarTitle: event.calendar?.title ?? "",
            color: rgb.map { .init(red: $0.redComponent, green: $0.greenComponent, blue: $0.blueComponent) }
                ?? .init(red: 0.5, green: 0.5, blue: 0.5),
            joinURL: MeetingLink.find(in: [event.url?.absoluteString, event.location, event.notes])
        )
    }
}
