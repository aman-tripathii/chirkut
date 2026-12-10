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

