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
            value.save()
            notch.setAppearance(value)
            onChange?(value)
        }
    }

    init(notch: NotchController) {
        self.notch = notch
        value = IslandAppearance.load()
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

/// The Appearance pane: theme and glass, colour, type size, island size and shape, motion.
struct AppearancePane: View {
    let settings: AppearanceSettings
    let beat: BeatMeter

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    row("Theme") {
                        Picker("", selection: settings.binding(\.theme)) {
                            ForEach(IslandAppearance.Theme.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden()
                    }
                    row("Glass") {
                        HStack {
                            Text("Solid").font(.caption).foregroundStyle(.secondary)
                            Slider(value: settings.binding(\.glassClarity), in: 0...1)
                            Text("Clear").font(.caption).foregroundStyle(.secondary)
                        }
                        .disabled(settings.value.theme == .black)
                    }
                    row("Accent") {
                        HStack(spacing: 10) {
                            ForEach(IslandAppearance.Accent.allCases) { accent in
                                Button { settings.value.accent = accent } label: {
                                    Circle().fill(accent.color).frame(width: 20, height: 20)
                                        .overlay(Circle().strokeBorder(.primary.opacity(settings.value.accent == accent ? 0.9 : 0), lineWidth: 2)
                                            .padding(-3))
                                }
                                .buttonStyle(.plain)
                                .help(accent.title)
                                .accessibilityLabel(accent.title)
                                .accessibilityIdentifier("appearance-accent-\(accent.rawValue)")
                            }
                        }
                    }
                }
                .padding(6)
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    row("Text size") {
                        HStack {
                            Slider(value: settings.binding(\.textOffset), in: -3...3, step: 1)
                            Text(offsetLabel).monospacedDigit().frame(width: 64, alignment: .trailing)
                        }
                    }
                    row("Closed width") {
                        HStack {
                            Text("Snug").font(.caption).foregroundStyle(.secondary)
                            Slider(value: settings.binding(\.closedWidth), in: 0...1, step: 0.05)
                                .accessibilityIdentifier("appearance-closed-width")
                            Text("Wide").font(.caption).foregroundStyle(.secondary)
                        }
                        .help("How far the closed notch reaches to each side. Wider fits longer lyric lines at full size.")
                    }
                    row("Open width") {
                        Picker("", selection: settings.binding(\.width)) {
                            ForEach(IslandAppearance.Width.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden()
                    }
                    row("Corners") {
                        HStack {
                            Text("Square").font(.caption).foregroundStyle(.secondary)
                            Slider(value: settings.binding(\.cornerRadius), in: 16...40, step: 2)
                            Text("Round").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    row("Display") {
                        Picker("", selection: settings.binding(\.display)) {
                            ForEach(IslandAppearance.Display.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden()
                    }
                    Text("On a display without a notch the island floats as a glass card below the top edge.")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("Let Chirkut out", isOn: settings.binding(\.creature))
                        .help("The character lives in your notch. It swings out of it, walks about, types while your agents work, waves when one needs you, cheers when one finishes, dances to your music, and floats down to the bottom of the screen on a balloon. Click to tickle it, or pick it up.")
                        .accessibilityIdentifier("appearance-creature")
                    if settings.value.creature {
                        row("Its size") {
                            HStack {
                                Slider(value: settings.binding(\.creatureSize), in: 72...200, step: 4)
                                    .accessibilityIdentifier("appearance-creature-size")
                                Text("\(Int(settings.value.creatureSize)) pt").monospacedDigit().frame(width: 52, alignment: .trailing)
                            }
                        }
                    }
                    Toggle("Show Chirkut's pictures in banners and empty tabs", isOn: settings.binding(\.character))
                        .help("Its face on the closed notch shows how your agents are doing, and it turns up in banners and empty tabs.")
                        .accessibilityIdentifier("appearance-character")
                    Toggle("Show the selected tab's name in the tab bar", isOn: settings.binding(\.tabLabels))
                    Toggle("Show plan usage beside the notch (Agents and Home)", isOn: settings.binding(\.showMeters))
                }
                .padding(6)
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    row("Animations") {
                        Picker("", selection: settings.binding(\.motion)) {
                            ForEach(IslandAppearance.Motion.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden()
                    }
                    row("Open on hover") {
                        HStack {
                            Slider(value: settings.binding(\.hoverDelay), in: 0...800, step: 50)
                            Text(settings.value.hoverDelay == 0 ? "Instantly" : "after \(Int(settings.value.hoverDelay)) ms")
                                .monospacedDigit().frame(width: 96, alignment: .trailing)
                        }
                    }
                }
                .padding(6)
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Show lyrics in the Music tab", isOn: settings.binding(\.lyrics))
                    HStack(spacing: 10) {
                        Toggle("Show the current line on the closed notch", isOn: settings.binding(\.lyricsUnderNotch))
                        LyricPlacePicker(settings: settings)
                    }
                    .disabled(!settings.value.lyrics)
                    Toggle("Animate the level meter beside the notch", isOn: settings.binding(\.animatedMeter))
                        .help("Moves while music plays. Costs up to 10% CPU all the time music is on. Move with the music costs less.")
                    Toggle("Move with the music: the meters follow the real beat", isOn: settings.binding(\.beatMeter))
                        .accessibilityIdentifier("appearance-beat")
                    Text("macOS asks to let Chirkut record system audio. Chirkut listens only to the app playing the song, only while it plays, and turns the sound into bar heights. Nothing is saved or sent.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if settings.value.beatMeter, beat.status == .silent {
                        HStack {
                            Text("No sound is reaching Chirkut. Allow it under System Audio Recording, then play the next song.")
                                .font(.caption).foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Open System Settings") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .accessibilityIdentifier("appearance-beat-settings")
                        }
                    }
                    Toggle("Show lyrics in English letters", isOn: settings.binding(\.romanizeLyrics))
                        .disabled(!settings.value.lyrics)
                        .help("Hindi, Punjabi and other scripts in Latin letters, converted on this Mac. Some words come out approximate.")
                    Text("Lyrics come from LRCLIB (lrclib.net), a free lyrics database. Chirkut sends it only the song's title, artist, album and length.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Show headphones and speakers connecting, with their battery", isOn: settings.binding(\.deviceBanners))
                    Toggle("Show browser downloads beside the notch", isOn: settings.binding(\.downloads))
                    Text("Downloads watches your Downloads folder for files a browser is still saving; macOS asks you to allow it the first time.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                Button("Reset to defaults") { settings.value = IslandAppearance() }
                    .accessibilityIdentifier("appearance-reset")
            }
        }
    }

    private var offsetLabel: String {
        let offset = Int(settings.value.textOffset)
        return offset == 0 ? "Default" : offset > 0 ? "+\(offset) pt" : "\u{2212}\(-offset) pt"
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title).frame(width: 96, alignment: .leading)
            content()
        }
    }
}
