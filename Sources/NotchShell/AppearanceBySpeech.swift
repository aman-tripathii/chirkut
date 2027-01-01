import Foundation

// The settings the assistant may change when asked ("make yourself bigger", "turn off lyrics").
// Only looks and behaviour inside Chirkut, all undone with one more sentence. Settings that ask
// macOS for a permission (sound capture, the Downloads folder) are not here on purpose.
extension IslandAppearance {
    public struct SettingProblem: LocalizedError, Equatable {
        public let text: String
        public var errorDescription: String? { text }
    }

    /// Name and what it takes, for the model.
    public static let spokenSettings: [(name: String, values: String)] = [
        ("character", "on or off: the character's face and poses"),
        ("character_out", "on or off: the character walks on the menu bar"),
        ("character_size", "72 to 200, or bigger / smaller"),
        ("text_size", "-3 to 3, or bigger / smaller"),
        ("accent", Accent.allCases.map(\.rawValue).joined(separator: ", ")),
        ("theme", Theme.allCases.map(\.rawValue).joined(separator: ", ")),
        ("width", Width.allCases.map(\.rawValue).joined(separator: ", ")),
        ("motion", Motion.allCases.map(\.rawValue).joined(separator: ", ")),
        ("resting", Resting.allCases.map(\.rawValue).joined(separator: ", ") + ": what the closed island shows"),
        ("lyrics", "on or off"),
        ("lyrics_on_island", "on or off: the lyric line on the closed island"),
        ("lyric_place", LyricPlace.allCases.map(\.rawValue).joined(separator: ", ")),
        ("romanize_lyrics", "on or off: Hindi lyrics in Latin letters"),
        ("tab_labels", "on or off"),
        ("meters", "on or off: the level meters by the notch"),
        ("device_banners", "on or off: a banner when headphones connect"),
        ("volume_and_brightness", "on or off: the volume and the brightness beside the notch when they change"),
    ]

    /// Changes one setting; returns what it is now, in words.
    public mutating func set(_ name: String, to value: String) throws -> String {
        let key = name.lowercased().replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: "-", with: "_")
        let word = value.lowercased().trimmingCharacters(in: .whitespaces)

        func flag(_ path: WritableKeyPath<IslandAppearance, Bool>, _ label: String) throws -> String {
            switch word {
            case "on", "true", "yes", "show", "enable", "enabled": self[keyPath: path] = true
            case "off", "false", "no", "hide", "disable", "disabled": self[keyPath: path] = false
            case "toggle": self[keyPath: path].toggle()
            default: throw SettingProblem(text: "\(key) takes on or off.")
            }
            return "\(label) is \(self[keyPath: path] ? "on" : "off")."
        }
        func number(_ path: WritableKeyPath<IslandAppearance, Double>, _ range: ClosedRange<Double>, step: Double, _ label: String) throws -> String {
            let now = self[keyPath: path]
            let wanted: Double
            switch word {
            case "bigger", "larger", "more", "up", "increase": wanted = now + step
            case "smaller", "less", "down", "decrease": wanted = now - step
            case "biggest", "largest", "max", "maximum": wanted = range.upperBound
            case "smallest", "min", "minimum": wanted = range.lowerBound
            default:
                guard let typed = Double(word) else { throw SettingProblem(text: "\(key) takes a number from \(Int(range.lowerBound)) to \(Int(range.upperBound)), or bigger / smaller.") }
                wanted = typed
            }
            self[keyPath: path] = min(max(wanted, range.lowerBound), range.upperBound)
            if self[keyPath: path] == now { return "\(label) is already \(Int(now)), the \(wanted > now ? "largest" : wanted < now ? "smallest" : "same")." }
            return "\(label) is now \(Int(self[keyPath: path]))."
        }
        func choice<T: RawRepresentable & CaseIterable>(_ path: WritableKeyPath<IslandAppearance, T>, _ label: String) throws -> String where T.RawValue == String {
            guard let found = T.allCases.first(where: { $0.rawValue.lowercased() == word.replacingOccurrences(of: " ", with: "") }) else {
                throw SettingProblem(text: "\(key) takes one of: \(T.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            self[keyPath: path] = found
            return "\(label) is \(found.rawValue)."
        }

        switch key {
        case "character": return try flag(\.character, "The character")
        case "character_out", "creature":
            let answer = try flag(\.creature, "The character on the menu bar")
            if creature { character = true }
            return answer
        case "character_size", "creature_size", "size": return try number(\.creatureSize, 72...200, step: 24, "The character's size")
        case "text_size": return try number(\.textOffset, -3...3, step: 1, "The text size")
        case "accent", "color", "colour": return try choice(\.accent, "The accent colour")
        case "theme": return try choice(\.theme, "The theme")
        case "width": return try choice(\.width, "The island's width")
        case "motion", "animation": return try choice(\.motion, "Motion")
        case "resting": return try choice(\.resting, "The closed island shows")
        case "lyrics": return try flag(\.lyrics, "Lyrics")
        case "lyrics_on_island": return try flag(\.lyricsUnderNotch, "The lyric line on the closed island")
        case "lyric_place": return try choice(\.lyricPlace, "The lyric line's place")
        case "romanize_lyrics": return try flag(\.romanizeLyrics, "Latin letters for lyrics")
        case "tab_labels": return try flag(\.tabLabels, "Tab labels")
        case "meters": return try flag(\.showMeters, "The meters")
        case "device_banners": return try flag(\.deviceBanners, "Device banners")
        case "volume_and_brightness", "level_keys": return try flag(\.levelKeys, "Volume and brightness beside the notch")
        default: throw SettingProblem(text: "There is no setting called \(key). Settings: \(Self.spokenSettings.map(\.name).joined(separator: ", ")), quiet, read_aloud, sounds, hey_chirkut.")
        }
    }
}
