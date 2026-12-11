import NotchShell
import Observation
import SwiftUI

/// Settings › Appearance: owns the stored island appearance and pushes every change to the notch.
@MainActor
@Observable
final class AppearanceSettings {
    private let notch: NotchController
    /// The app reacts to settings it owns (starting the downloads watcher).
    @ObservationIgnored var onChange: ((IslandAppearance) -> Void)?

    var value: IslandAppearance {
        didSet {
            guard value != oldValue else { return }
            if !Demo.isOn { value.save() }
            notch.setAppearance(value)
            onChange?(value)
        }
    }

    init(notch: NotchController) {
        self.notch = notch
        var loaded = IslandAppearance.load()
        // Demo: no lyric line under the closed notch, whatever song is playing (not saved).
        if Demo.isOn { loaded.lyricsUnderNotch = false }
        value = loaded
        notch.setAppearance(value)
    }

    func binding<T>(_ keyPath: WritableKeyPath<IslandAppearance, T>) -> Binding<T> {
        Binding(get: { self.value[keyPath: keyPath] }, set: { self.value[keyPath: keyPath] = $0 })
    }
}

/// Under the notch or beside it.
struct LyricPlacePicker: View {
    let settings: AppearanceSettings

    var body: some View {
        Picker("", selection: settings.binding(\.lyricPlace)) {
            ForEach(IslandAppearance.LyricPlace.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden()
        .controlSize(.small)
        .fixedSize()
        .disabled(!settings.value.lyricsUnderNotch)
        .help("Under: one line below the notch, which steps aside when the pointer comes near. Beside: split around the notch, so nothing below is covered; it can cover menus or menu bar icons.")
        .accessibilityIdentifier("lyric-place")
    }
}

