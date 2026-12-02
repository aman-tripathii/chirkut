import Foundation

/// One thing the island shows. Agent-agnostic: the app maps agent sessions (and later media and
/// assistant activity) onto items, so NotchShell never imports a feature module.
public struct IslandItem: Identifiable, Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case needsYou
        case working
        case idle
        case done
    }

    public let id: String
    public let title: String
    public let detail: String?
    public let status: Status
    /// When `status` began; drives the card's timer.
    public let since: Date
    /// A short figure shown before the timer, e.g. a cost.
    public let trailing: String?
    /// The app the item lives in (Terminal, VS Code...), shown with its real icon.
    public let iconBundleID: String?
    /// Whether a typed reply can be delivered to it.
    public let canReply: Bool

    public init(
        id: String, title: String, detail: String?, status: Status, since: Date, trailing: String? = nil,
        iconBundleID: String? = nil, canReply: Bool = false
    ) {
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

    public init(title: String, subtitle: String, isPlaying: Bool, appBundleID: String?) {
        self.title = title
        self.subtitle = subtitle
        self.isPlaying = isPlaying
        self.appBundleID = appBundleID
    }

    /// Button ids sent through `NotchController.onMediaAction`.
    public enum Action: String, Sendable {
        case previous, playPause, next
    }
}
