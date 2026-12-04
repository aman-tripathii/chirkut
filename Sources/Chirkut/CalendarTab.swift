import AppKit
import CalendarKit
import NotchShell
import SwiftUI

/// The Calendar tab: today's date and the week on the left, upcoming events on the right.
struct CalendarTab: View {
    let store: CalendarStore

    var body: some View {
        Group {
            switch store.access {
            case .granted: content
            case .notDetermined:
                notice("Show your upcoming events and meeting links here. Chirkut only reads your calendar.",
                       button: "Allow Calendar access", id: "calendar-allow") { store.requestAccess() }
            case .denied:
                notice("Calendar access is off for Chirkut.",
                       button: "Open Privacy Settings", id: "calendar-open-settings") { store.openPrivacySettings() }
            case .unavailable:
                notice("Calendar needs the packaged app. Run scripts/package.sh and open Chirkut.app.",
                       button: nil, id: "calendar-unavailable") {}
            }
        }
        .onAppear { store.reload() }
    }

    private var content: some View {
        // Relative labels ("in 12 min") and dropping ended events need a clock.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let groups = DayGroup.group(store.events, now: context.date)
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    DateColumn(now: context.date, busyDays: Set(groups.map(\.day)))
                    if !store.hasGoogle {
                        Button { store.openInternetAccounts() } label: {
                            Label("Add Google Calendar", systemImage: "plus.circle.fill")
                                .font(.island(11, weight: .semibold)).foregroundStyle(Color.agentAccent)
                        }
                        .buttonStyle(.plain)
                        .help("Adds your Google account in System Settings; its calendars then show here")
                        .accessibilityIdentifier("calendar-add-google")
                    }
                }
                .frame(width: 150)
                if groups.isEmpty {
                    Text("Nothing on your calendar for the next \(CalendarStore.daysAhead) days.")
                        .font(.island(12)).foregroundStyle(.white.opacity(0.5))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(groups) { group in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(group.label.uppercased())
                                        .font(.island(10, weight: .semibold)).foregroundStyle(.white.opacity(0.45))
                                    ForEach(group.events) { EventRow(event: $0, now: context.date) }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollIndicators(.never)
                }
            }
            .padding(.horizontal, 4)
        }
    }

    private func notice(_ text: String, button: String?, id: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "calendar").font(.island(22)).foregroundStyle(.white.opacity(0.4))
            Text(text).font(.island(12)).foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center).frame(maxWidth: 320)
            if let button {
                Button(button, action: action)
                    .buttonStyle(PressScaleStyle())
                    .font(.island(12, weight: .medium))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.white.opacity(0.14), in: Capsule())
                    .accessibilityIdentifier(id)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Weekday, the big date, and a seven-day strip with a dot under days that have events.
private struct DateColumn: View {
    let now: Date
    let busyDays: Set<Date>

    var body: some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        VStack(alignment: .leading, spacing: 2) {
            Text(now.formatted(.dateTime.weekday(.wide)).uppercased())
                .font(.island(11, weight: .semibold)).foregroundStyle(.red.opacity(0.9))
            Text(now.formatted(.dateTime.day()))
                .font(.island(38, weight: .semibold, design: .rounded)).foregroundStyle(.white)
            Text(now.formatted(.dateTime.month(.wide).year()))
                .font(.island(11)).foregroundStyle(.white.opacity(0.5))
            HStack(spacing: 4) {
                ForEach(days, id: \.self) { day in
                    VStack(spacing: 3) {
                        Text(day.formatted(.dateTime.weekday(.narrow)))
                            .font(.island(9)).foregroundStyle(.white.opacity(0.4))
                        Text(day.formatted(.dateTime.day()))
                            .font(.island(11, weight: day == today ? .bold : .regular))
                            .foregroundStyle(day == today ? .black : .white.opacity(0.8))
                            .frame(width: 17, height: 17)
                            .background(day == today ? Color.white : .clear, in: Circle())
                        Circle().fill(.white.opacity(busyDays.contains(day) ? 0.6 : 0)).frame(width: 3, height: 3)
                    }
                }
            }
            .padding(.top, 10)
        }
    }
}

private struct EventRow: View {
    let event: CalendarEvent
    let now: Date

    var body: some View {
        let timing = event.timing(at: now)
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Color(red: event.color.red, green: event.color.green, blue: event.color.blue))
                .frame(width: 3, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title).font(.island(12, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                Text(subtitle(timing)).font(.island(11)).foregroundStyle(timingColor(timing)).lineLimit(1)
            }
            Spacer(minLength: 6)
            if let url = event.joinURL {
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Label("Join", systemImage: "video.fill")
                        .font(.island(11, weight: .semibold))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(joinTint(timing), in: Capsule())
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityIdentifier("calendar-join")
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onTapGesture { openCalendarApp() }
        .accessibilityIdentifier("calendar-event-row")
    }

    private func subtitle(_ timing: CalendarEvent.Timing) -> String {
        let place = event.location.map { " · \($0)" } ?? ""
        switch timing {
        case .allDay: return "All day" + place
        case .now(let left): return "Now, \(left) min left" + place
        case .soon(let minutes): return "In \(minutes) min" + place
        case .later, .ended:
            return "\(event.start.formatted(date: .omitted, time: .shortened))–\(event.end.formatted(date: .omitted, time: .shortened))" + place
        }
    }

    /// Colour only for state (docs/DESIGN.md): green while it runs, orange when it is close.
    private func timingColor(_ timing: CalendarEvent.Timing) -> Color {
        switch timing {
        case .now: return .green
        case .soon(let minutes) where minutes <= 10: return .orange
        default: return .white.opacity(0.55)
        }
    }

    private func joinTint(_ timing: CalendarEvent.Timing) -> Color {
        switch timing {
        case .now: return .green.opacity(0.75)
        case .soon(let minutes) where minutes <= 10: return .orange.opacity(0.75)
        default: return .white.opacity(0.14)
        }
    }

    private func openCalendarApp() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }
}
