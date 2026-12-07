import Foundation
import NotchShell
import Observation
import SwiftUI

/// Quiet: no sounds, and the notch never opens by itself. The closed notch still shows what waits,
/// and everything the user opens works. Message banners are not shown at all, so nobody watching a
/// shared screen reads them.
@MainActor
@Observable
final class QuietMode {
    static let key = "quiet.hours"

    var hours: QuietHours {
        didSet { if let data = try? JSONEncoder().encode(hours) { UserDefaults.standard.set(data, forKey: Self.key) } }
    }

    init() {
        hours = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(QuietHours.self, from: $0) } ?? QuietHours()
    }

    var isQuiet: Bool { hours.isQuiet(at: .now) }

    /// A time of day as a date, for the pickers.
    func time(_ keyPath: WritableKeyPath<QuietHours, Int>) -> Binding<Date> {
        Binding(
            get: { Calendar.current.startOfDay(for: .now).addingTimeInterval(Double(self.hours[keyPath: keyPath] * 60)) },
            set: {
                let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
                self.hours[keyPath: keyPath] = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
                self.hours.skipUntil = nil
            }
        )
    }
}

/// Settings › General.
struct QuietSection: View {
    let quiet: QuietMode
    let onToggle: () -> Void

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                // Re-read every 10 s, so the row is right when an hour or the schedule ends.
                TimelineView(.periodic(from: .now, by: 10)) { _ in
                    HStack {
                        Label(status, systemImage: quiet.isQuiet ? "moon.fill" : "moon")
                        Spacer()
                        Button(quiet.isQuiet ? "End quiet" : "Quiet for 1 hour", action: onToggle)
                            .accessibilityIdentifier("quiet-toggle")
                    }
                }
                HStack(spacing: 8) {
                    Toggle("Every day from", isOn: Binding(get: { quiet.hours.scheduled }, set: {
                        quiet.hours.scheduled = $0
                        quiet.hours.skipUntil = nil
                    }))
                    .accessibilityIdentifier("quiet-scheduled")
                    Group {
                        DatePicker("", selection: quiet.time(\.from), displayedComponents: .hourAndMinute)
                            .accessibilityIdentifier("quiet-from")
                        Text("to")
                        DatePicker("", selection: quiet.time(\.to), displayedComponents: .hourAndMinute)
                            .accessibilityIdentifier("quiet-to")
                    }
                    .labelsHidden()
                    .disabled(!quiet.hours.scheduled)
                }
                Text("No sounds, no message banners, and the notch does not open by itself. Good for screen sharing and nights. The closed notch still shows when an agent needs you. Shortcut: ⌃⌥Q.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Text("Quiet")
        }
    }

    private var status: String {
        guard quiet.isQuiet else { return "Quiet is off" }
        if let until = quiet.hours.until, until > .now { return "Quiet until \(until.formatted(date: .omitted, time: .shortened))" }
        return "Quiet now, on schedule"
    }
}
