import SwiftUI

/// How the island looks, set in Settings › Appearance. Stored as JSON in UserDefaults; every field
/// has a default, so a stored value from an older build still decodes.
///
/// The defaults are the owner's own setup (2026-12-07). Anything that asks for a macOS permission
/// (`beatMeter`, `downloads`) stays off until chosen.
public struct IslandAppearance: Codable, Hashable, Sendable {
    public enum Accent: String, Codable, CaseIterable, Identifiable, Sendable {
        // No blue and no violet or pink anywhere in Chirkut (docs/DESIGN.md). A stored
        // "blue" or "pink" from before 2026-12-10 decodes to the default.
        case orange, amber, green, teal, graphite
        public var id: String { rawValue }
        public var title: String { rawValue.capitalized }
        public var color: Color {
            switch self {
            case .orange: Color(red: 0.93, green: 0.58, blue: 0.36)
            case .amber: Color(red: 0.96, green: 0.74, blue: 0.30)
            case .green: Color(red: 0.36, green: 0.80, blue: 0.48)
            case .teal: Color(red: 0.30, green: 0.78, blue: 0.80)
            case .graphite: Color(white: 0.82)
            }
        }
    }

    public enum Theme: String, Codable, CaseIterable, Identifiable, Sendable {
        /// Liquid Glass: black at the top, the wallpaper showing through at the bottom.
        case glass
        /// Solid black, like the hardware notch.
        case black
        /// Glass tinted with the accent colour.
        case tinted
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .glass: "Glass"
            case .black: "Black"
            case .tinted: "Tinted glass"
            }
        }
    }

    public enum Width: String, Codable, CaseIterable, Identifiable, Sendable {
        case compact, standard, wide
        public var id: String { rawValue }
        public var title: String { rawValue.capitalized }
        var scale: CGFloat {
            switch self {
            case .compact: 0.9
            case .standard: 1
            case .wide: 1.12
            }
        }
    }

    public enum Display: String, Codable, CaseIterable, Identifiable, Sendable {
        /// The built-in notched display when there is one, otherwise the one with the menu bar.
        case automatic
        /// Always the display with the menu bar (set in System Settings › Displays).
        case menuBar
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .automatic: "Automatic"
            case .menuBar: "Menu bar display"
            }
        }
    }

    /// What the closed island shows beside the cutout.
    public enum Resting: String, Codable, CaseIterable, Identifiable, Sendable {
        /// Agents when any are running, otherwise what is playing.
        case automatic
        case agents
        case music
        /// Agents on the left of the cutout, music on the right.
        case both
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .automatic: "Auto"
            case .agents: "Agents"
            case .music: "Music"
            case .both: "Both"
            }
        }
    }

    /// The Home tab's widgets, in the order they show (the widget editing image).
    public enum HomeWidget: String, Codable, CaseIterable, Identifiable, Sendable {
        case music, system, timer, weather, agent, headphones, undo, todos
        public var id: String { rawValue }
        /// Home shows at most this many side by side (wider would not fit a laptop screen).
        public static let maxShown = 4
        public static let defaults: [HomeWidget] = [.music, .system, .agent]
        /// The strip at Home's right edge that holds the widget edit button.
        public static let editGutter: CGFloat = 30
        public var title: String {
            switch self {
            case .music: "Now Playing"
            case .system: "CPU, Temp & RAM"
            case .timer: "Focus Timer"
            case .weather: "Weather"
            case .agent: "Coding Agent"
            case .headphones: "Headphones"
            case .undo: "Undo"
            case .todos: "To-dos"
            }
        }
        public var symbol: String {
            switch self {
            case .music: "music.note"
            case .system: "cpu"
            case .timer: "timer"
            case .weather: "cloud.sun.fill"
            case .agent: "sparkles"
            case .headphones: "headphones"
            case .undo: "arrow.uturn.backward"
            case .todos: "checklist"
            }
        }
        /// The column's width in the Home tab.
        public var width: CGFloat {
            switch self {
            case .music: 236
            case .system: 358
            case .timer: 292
            case .weather: 214
            case .agent: 220
            case .headphones: 230
            case .undo: 230
            case .todos: 200
            }
        }
    }

    /// Where the closed island shows the lyric line.
    public enum LyricPlace: String, Codable, CaseIterable, Identifiable, Sendable {
        case under
        /// Split around the notch, inside the menu bar's height.
        case beside
        public var id: String { rawValue }
        public var title: String { rawValue.capitalized }
    }

    public enum Motion: String, Codable, CaseIterable, Identifiable, Sendable {
        /// Springs with a little overshoot (Stageshow's island timing).
        case lively
        /// Short eases, no overshoot.
        case calm
        /// Instant changes.
        case off
        public var id: String { rawValue }
        public var title: String { rawValue.capitalized }
    }

    /// Points added to every text size in the island (−3…+3).
    public var textOffset: Double = -2
    public var accent: Accent = .teal
    public var theme: Theme = .glass
    /// How much of the wallpaper shows through the lower half of the glass, 0…1.
    public var glassClarity: Double = 0.5
    public var width: Width = .standard
    /// How far the closed island reaches past the notch, 0 (snug) … 1 (wide).
    public var closedWidth: Double = 0
    /// The bottom corners' roundness, 16…40 pt.
    public var cornerRadius: Double = 32
    public var tabLabels = true
    public var showMeters = true
    public var motion: Motion = .lively
    /// Delay before hovering opens the island, in milliseconds.
    public var hoverDelay: Double = 250
    /// Look up lyrics for the playing song (on lrclib.net) and show them in the Music tab.
    public var lyrics = true
    /// Show the current lyric line on the closed island while music plays (`lyricPlace` says where).
    public var lyricsUnderNotch = true
    public var lyricPlace: LyricPlace = .under
    /// Show lyrics in other scripts (Devanagari, Gurmukhi...) in Latin letters, converted on this Mac.
    public var romanizeLyrics = false
    /// Move the level meters while music plays. Core Animation draws them, so it costs almost
    /// nothing (it was up to 10% CPU when the meter was an animated symbol).
    public var animatedMeter = true
    /// Colour the level meter with the playing song's album art.
    public var meterColours = true
    /// The level meters follow the playing app's real sound (needs System Audio Recording).
    public var beatMeter = false
    /// Show Chirkut's character: its face on the closed island, its poses in banners and empty tabs.
    /// Off until the user turns it on (the owner's rule, 2026-12-07).
    public var character = false
    /// Let the character out: it lives in the notch, walks the menu bar beside it and reacts to
    /// agents, music and Quiet. Off until the user turns it on.
    public var creature = false
    /// How tall the character stands, 72…200 pt.
    public var creatureSize: Double = 96
    /// Before Chirkut clicks in an app, the character goes to the button and points at it, then nods or shrugs.
    /// Off until the user turns it on.
    public var creaturePoints = false
    /// Which display the island lives on.
    public var display: Display = .automatic
    /// A banner when headphones or a speaker connect, with the battery.
    public var deviceBanners = true
    /// The volume and the brightness beside the notch when they change.
    public var levelKeys = true
    /// Browser downloads on the resting island (asks for Downloads folder access).
    public var downloads = false
    public var homeWidgets: [HomeWidget] = HomeWidget.defaults
    public var resting: Resting = .both

    public init() {}

    /// The defaults, but for what other pages own: the character and Home's widgets.
    public func resetForNotchPage() -> IslandAppearance {
        var fresh = IslandAppearance()
        fresh.character = character
        fresh.creature = creature
        fresh.creatureSize = creatureSize
        fresh.creaturePoints = creaturePoints
        fresh.homeWidgets = homeWidgets
        return fresh
    }

    /// The hover delay as a duration.
    public var hoverDuration: Duration { .milliseconds(Int(hoverDelay)) }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = IslandAppearance()
        textOffset = try c.decodeIfPresent(Double.self, forKey: .textOffset) ?? d.textOffset
        accent = (try? c.decodeIfPresent(Accent.self, forKey: .accent)) ?? d.accent
        theme = (try? c.decodeIfPresent(Theme.self, forKey: .theme)) ?? d.theme
        glassClarity = try c.decodeIfPresent(Double.self, forKey: .glassClarity) ?? d.glassClarity
        width = (try? c.decodeIfPresent(Width.self, forKey: .width)) ?? d.width
        closedWidth = min(max(try c.decodeIfPresent(Double.self, forKey: .closedWidth) ?? d.closedWidth, 0), 1)
        cornerRadius = try c.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? d.cornerRadius
        tabLabels = try c.decodeIfPresent(Bool.self, forKey: .tabLabels) ?? d.tabLabels
        showMeters = try c.decodeIfPresent(Bool.self, forKey: .showMeters) ?? d.showMeters
        motion = (try? c.decodeIfPresent(Motion.self, forKey: .motion)) ?? d.motion
        hoverDelay = try c.decodeIfPresent(Double.self, forKey: .hoverDelay) ?? d.hoverDelay
        lyrics = try c.decodeIfPresent(Bool.self, forKey: .lyrics) ?? d.lyrics
        lyricsUnderNotch = try c.decodeIfPresent(Bool.self, forKey: .lyricsUnderNotch) ?? d.lyricsUnderNotch
        lyricPlace = (try? c.decodeIfPresent(LyricPlace.self, forKey: .lyricPlace)) ?? d.lyricPlace
        romanizeLyrics = try c.decodeIfPresent(Bool.self, forKey: .romanizeLyrics) ?? d.romanizeLyrics
        animatedMeter = try c.decodeIfPresent(Bool.self, forKey: .animatedMeter) ?? d.animatedMeter
        meterColours = try c.decodeIfPresent(Bool.self, forKey: .meterColours) ?? d.meterColours
        beatMeter = try c.decodeIfPresent(Bool.self, forKey: .beatMeter) ?? d.beatMeter
        character = try c.decodeIfPresent(Bool.self, forKey: .character) ?? d.character
        creatureSize = min(max(try c.decodeIfPresent(Double.self, forKey: .creatureSize) ?? d.creatureSize, 72), 200)
        creature = try c.decodeIfPresent(Bool.self, forKey: .creature) ?? d.creature
        creaturePoints = try c.decodeIfPresent(Bool.self, forKey: .creaturePoints) ?? d.creaturePoints
        display = (try? c.decodeIfPresent(Display.self, forKey: .display)) ?? d.display
        deviceBanners = try c.decodeIfPresent(Bool.self, forKey: .deviceBanners) ?? d.deviceBanners
        levelKeys = try c.decodeIfPresent(Bool.self, forKey: .levelKeys) ?? d.levelKeys
        downloads = try c.decodeIfPresent(Bool.self, forKey: .downloads) ?? d.downloads
        let widgets = (try? c.decodeIfPresent([String].self, forKey: .homeWidgets))?.compactMap(HomeWidget.init(rawValue:))
        homeWidgets = widgets.map { $0.isEmpty ? d.homeWidgets : Array($0.prefix(HomeWidget.maxShown)) } ?? d.homeWidgets
        resting = (try? c.decodeIfPresent(Resting.self, forKey: .resting)) ?? d.resting
    }

    // The closed island past each side of the notch. At 0 each just fits its content (a two-digit
    // session count in `closedBothWing`).

    /// One thing showing: an icon each side.
    var closedSlot: CGFloat { 34 + 20 * closedWidth }
    /// Agents and music together.
    var closedBothWing: CGFloat { 66 + 20 * closedWidth }
    /// With the lyric line under it: wider fits longer lines at full size.
    var closedLyricWing: CGFloat { 66 + 63 * closedWidth }

    /// Room for half a lyric line on each side, past the icons.
    var closedLyricText: CGFloat { 136 + 40 * closedWidth }

    static let key = "island.appearance"

    /// The stored appearance, or the defaults.
    public static func load(_ defaults: UserDefaults = .standard) -> IslandAppearance {
        guard let data = defaults.data(forKey: key),
              let value = try? JSONDecoder().decode(IslandAppearance.self, from: data) else { return IslandAppearance() }
        return value
    }

    public func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}

/// The appearance the island draws with right now. Views read it while they render; the island
/// re-renders as a whole when it changes (NotchView keys its tree on the appearance).
@MainActor
public enum IslandStyle {
    public internal(set) static var current = IslandAppearance()
}

extension Font {
    /// The island's type: a system size shifted by Settings › Appearance › Text size.
    @MainActor
    public static func island(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        .system(size: max(8, size + IslandStyle.current.textOffset), weight: weight, design: design)
    }
}
