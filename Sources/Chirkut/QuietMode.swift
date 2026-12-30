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
    static let sharingKey = "quiet.sharing"

    var hours: QuietHours {
        didSet {
            if let data = try? JSONEncoder().encode(hours) { UserDefaults.standard.set(data, forKey: Self.key) }
            recheck()
        }
    }

    /// Whether it is quiet, kept current for what draws it (the menu bar's closed eyes): set when
    /// quiet is switched, and checked every 30 seconds so an hour or a schedule ending shows too.
    /// Only a change is written, so nothing redraws in between.
    private(set) var isQuietNow = false
    /// Whether that is only because the screen is shared.
    private(set) var isSharingQuietNow = false
    @ObservationIgnored private var timer: Timer?
    /// Runs only while the setting is on: macOS sends no notice when sharing starts. One check takes about 20 microseconds.
    @ObservationIgnored private var sharingTimer: Timer?
    @ObservationIgnored private var sharing: SharingQuiet
    /// Sharing just made it quiet: stop talking and take a message off the screen.
    @ObservationIgnored var onSharingQuiet: () -> Void = {}

    /// Quiet while the screen is shared, recorded or mirrored. On until the user turns it off.
    var whileSharing: Bool {
        didSet {
            UserDefaults.standard.set(whileSharing, forKey: Self.sharingKey)
            sharing.enabled = whileSharing
            watchSharing()
        }
    }

    init() {
        let whileSharing = UserDefaults.standard.object(forKey: Self.sharingKey) as? Bool ?? true
        self.whileSharing = whileSharing
        sharing = SharingQuiet(enabled: whileSharing)
        hours = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(QuietHours.self, from: $0) } ?? QuietHours()
        recheck()
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.recheck() } }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        watchSharing()
    }

    /// Asked right before anything is shown or said, so it looks at the screen's state then, not at the last check.
    var isQuiet: Bool { hours.isQuiet(at: .now) || isSharingQuiet }

    private var isSharingQuiet: Bool {
        guard whileSharing else { return false }
        sharing.update(watched: ScreenWatch.isWatched, at: .now)
        return sharing.isQuiet
    }

    /// On: for an hour, also when only sharing makes it quiet now. Off: over, whatever the reason.
    func set(_ on: Bool) {
        if on {
            if !hours.isQuiet(at: .now) { hours.toggle(at: .now) }
        } else {
            sharing.end()
            if hours.isQuiet(at: .now) { hours.toggle(at: .now) }
        }
        recheck()
    }

    private func watchSharing() {
        sharingTimer?.invalidate()
        sharingTimer = nil
        recheck()
        guard whileSharing else { return }
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.recheck() } }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        sharingTimer = timer
    }

    private func recheck() {
        let onlySharing = isSharingQuiet && !hours.isQuiet(at: .now)
        let now = isQuiet, began = onlySharing && !isQuietNow
        if now != isQuietNow { isQuietNow = now }
        if onlySharing != isSharingQuietNow { isSharingQuietNow = onlySharing }
        if began { onSharingQuiet() }
    }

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

