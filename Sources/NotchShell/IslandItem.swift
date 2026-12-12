import Foundation

/// One thing the island shows. Agent-agnostic: the app maps agent sessions (and later media and
/// assistant activity) onto items, so NotchShell never imports a feature module.
public struct IslandItem: Identifiable, Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case needsYou
        case working
        case idle
        case done
        /// An error ended its turn.
        case failed
    }

    public let id: String
    public let title: String
    public let detail: String?
    public let status: Status
    /// When `status` began; drives the card's timer.
    public let since: Date
    /// A short figure shown before the timer, e.g. a cost.
    public let trailing: String?
    /// Its project is muted: it never makes a sound or opens the island.
    public let muted: Bool
    /// What its running helpers are doing ("Explore · Read Auth.swift").
    public let helpers: [String]
    /// How full the session's context is ("62%" or "272k"), and whether it is nearly full.
    public let context: String?
    public let contextHigh: Bool
    /// The app the item lives in (Terminal, VS Code...), shown with its real icon.
    public let iconBundleID: String?
    /// Whether a typed reply can be delivered to it.
    public let canReply: Bool
    /// The latest file edit, shown on demand in the diff card.
    public let diff: IslandDiff?
    /// What it did lately, oldest first ("Read Auth.swift", "Ran npm test"), for the checklist.
    public let steps: [String]
    /// The first line of the agent's last answer, once it finished.
    public let answer: String?
    /// Whether the island may interrupt it (working, in iTerm or tmux).
    public let canStop: Bool
    /// Whether the island may type /compact into it (idle or done, in a terminal).
    public let canCompact: Bool

    /// The helper lines shown under its row: three, or two and "and N more".
    var helperLines: [String] {
        helpers.count <= 3 ? helpers : Array(helpers.prefix(2)) + ["and \(helpers.count - 2) more"]
    }

    public init(
        id: String, title: String, detail: String?, status: Status, since: Date, trailing: String? = nil,
        iconBundleID: String? = nil, canReply: Bool = false, diff: IslandDiff? = nil, steps: [String] = [],
        answer: String? = nil, canStop: Bool = false, canCompact: Bool = false,
        context: String? = nil, contextHigh: Bool = false, helpers: [String] = [],
        muted: Bool = false
    ) {
        self.muted = muted
        self.helpers = helpers
        self.context = context
        self.contextHigh = contextHigh
        self.answer = answer
        self.canStop = canStop
        self.canCompact = canCompact
        self.diff = diff
        self.steps = steps
        self.id = id
        self.title = title
        self.detail = detail
        self.status = status
        self.since = since
        self.trailing = trailing
        self.iconBundleID = iconBundleID
        self.canReply = canReply
    }
}

/// A labelled meter, e.g. a plan's 5-hour usage.
public struct IslandGauge: Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
    /// 0...1; clamped when drawn.
    public let fraction: Double
    /// e.g. "42% · resets 3:10 PM".
    public let caption: String

    public init(id: String, label: String, fraction: Double, caption: String) {
        self.id = id
        self.label = label
        self.fraction = fraction
        self.caption = caption
    }
}

extension Array where Element == IslandItem {
    /// The status the compact island shows: the most urgent one present.
    public var headlineStatus: IslandItem.Status? {
        if contains(where: { $0.status == .needsYou }) { return .needsYou }
        if contains(where: { $0.status == .failed }) { return .failed }
        if contains(where: { $0.status == .working }) { return .working }
        if contains(where: { $0.status == .done }) { return .done }
        return isEmpty ? nil : .idle
    }
}

/// What is playing, for the island's media row. Agent-agnostic like everything in NotchShell.
public struct IslandMedia: Equatable, Sendable {
    public let title: String
    public let subtitle: String
    public let isPlaying: Bool
    /// Bundle id of the playing app, for its icon.
    public let appBundleID: String?
    /// Seconds, when the player reports them.
    public let position: Double?
    public let duration: Double?
    /// Album art as image data, when known.
    public let artwork: Data?
    /// When `position` was read; while playing, the island moves the bar on from there.
    public let capturedAt: Date
    /// Whether shuffle is on; nil when the player does not say.
    public let shuffle: Bool?
    /// A song, a film, a podcast...: the character reacts to it.
    public var kind: MediaKind = .unknown

    /// What gives this song its own rhythm on the level meters: title, artist and length.
    public var rhythmSeed: String { "\(title)|\(subtitle)|\(Int(duration ?? 0))" }

    /// The same, with its kind set.
    public func with(kind: MediaKind) -> IslandMedia { var copy = self; copy.kind = kind; return copy }

    /// The position now: the reading plus the time since, while playing; never past the end.
    public func position(at now: Date) -> Double? {
        guard let position else { return nil }
        let moved = isPlaying ? position + max(0, now.timeIntervalSince(capturedAt)) : position
        return duration.map { min(moved, $0) } ?? moved
    }

    public init(title: String, subtitle: String, isPlaying: Bool, appBundleID: String?,
                position: Double? = nil, duration: Double? = nil, artwork: Data? = nil,
                capturedAt: Date = Date(), shuffle: Bool? = nil) {
        self.shuffle = shuffle
        self.artwork = artwork
        self.capturedAt = capturedAt
        self.title = title
        self.subtitle = subtitle
        self.isPlaying = isPlaying
        self.appBundleID = appBundleID
        self.position = position
        self.duration = duration
    }

    /// Button ids sent through `NotchController.onMediaAction`.
    public enum Action: String, Sendable {
        case previous, playPause, next, shuffle, open
    }
}

/// A file change for the diff card. Agent-agnostic: the app maps an agent's edit onto it.
public struct IslandDiff: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case context, added, removed }

    public let path: String
    public let lines: [(kind: Kind, text: String)]

    public init(path: String, lines: [(kind: Kind, text: String)]) {
        self.path = path
        self.lines = lines
    }

    public var fileName: String { URL(fileURLWithPath: path).lastPathComponent }
    public var added: Int { lines.filter { $0.kind == .added }.count }
    public var removed: Int { lines.filter { $0.kind == .removed }.count }

    public static func == (lhs: IslandDiff, rhs: IslandDiff) -> Bool {
        lhs.path == rhs.path && lhs.lines.count == rhs.lines.count
            && zip(lhs.lines, rhs.lines).allSatisfy { $0.kind == $1.kind && $0.text == $1.text }
    }
}
