import Foundation

/// A short-lived notice at the top of the open island, on whatever tab is showing: a meeting
/// about to start, later "Claude finished". It peeks the island open and goes away on its own.
public struct IslandBanner: Identifiable, Equatable, Sendable {
    public enum Tint: Equatable, Sendable {
        case neutral
        /// Something is about to happen (orange).
        case soon
        /// Something is happening now (green).
        case now
        /// Something finished (green, like the done dot).
        case done
        /// Something went wrong (red).
        case failed
    }

    public struct Action: Equatable, Sendable {
        public let id: String
        public let label: String
        public let symbol: String?
        public let isPrimary: Bool

        public init(id: String, label: String, symbol: String? = nil, isPrimary: Bool = false) {
            self.id = id; self.label = label; self.symbol = symbol; self.isPrimary = isPrimary
        }
    }

    /// The action id the close button sends.
    public static let dismissID = "dismiss"

    public let id: String
    public let symbol: String
    public let title: String
    public let subtitle: String
    public let tint: Tint
    public let actions: [Action]
    /// When it leaves the island even if nobody acted on it.
    public let until: Date
    /// The app it is about (a session's terminal or editor), shown with its real icon.
    public let iconBundleID: String?
    /// A level shown as a ring with its percentage (a device's battery), 0…1.
    public let ring: Double?
    /// Several levels instead of one ring (left, right and case), 0…1, each with its short name.
    public let rings: [Ring]
    public struct Ring: Equatable, Sendable {
        public let label: String, value: Double
        public init(label: String, value: Double) { self.label = label; self.value = value }
    }
    /// A small line above the title ("Connected").
    public let eyebrow: String?

    public init(id: String, symbol: String, title: String, subtitle: String, tint: Tint = .neutral,
                actions: [Action] = [], until: Date, iconBundleID: String? = nil, ring: Double? = nil,
                rings: [Ring] = [], eyebrow: String? = nil) {
        self.id = id; self.symbol = symbol; self.title = title; self.subtitle = subtitle
        self.tint = tint; self.actions = actions; self.until = until; self.iconBundleID = iconBundleID
        self.ring = ring; self.rings = rings; self.eyebrow = eyebrow
    }

    /// A headset or speaker connected (the AirPods image): its name, and its battery as a ring
    /// when it reports one, or a ring each for `parts` (left, right and case).
    public static func connected(name: String, symbol: String, battery: Int?, parts: [(label: String, percent: Int)] = [], until: Date) -> IslandBanner {
        func share(_ percent: Int) -> Double { Double(min(max(percent, 0), 100)) / 100 }
        return IslandBanner(id: "connected-\(name)", symbol: symbol, title: name, subtitle: "",
                     tint: .now, until: until, ring: battery.map(share), rings: parts.map { Ring(label: $0.label, value: share($0.percent)) },
                     eyebrow: "Connected")
    }
}

extension IslandBanner {
    public static let finishedPrefix = "finished-"
    public static let replyAction = "reply"
    public static let openAction = "open"

    /// "Sakama finished" with the answer's first line, Open and (when typing works) Reply. Several
    /// finishing together share one banner.
    public static func finished(_ items: [IslandItem], until: Date) -> IslandBanner? {
        guard let first = items.first else { return nil }
        if items.count > 1 {
            return IslandBanner(
                id: finishedPrefix + first.id, symbol: "checkmark.circle.fill",
                title: "\(items.count) sessions finished",
                subtitle: items.map(\.title).joined(separator: ", "),
                tint: .done, actions: [.init(id: openAction, label: "Open")], until: until
            )
        }
        var actions: [Action] = [.init(id: openAction, label: "Open")]
        if first.canReply {
            actions.append(.init(id: replyAction, label: "Reply", symbol: "arrowshape.turn.up.left.fill", isPrimary: true))
        }
        return IslandBanner(
            id: finishedPrefix + first.id, symbol: "checkmark.circle.fill",
            title: "\(first.title) finished",
            subtitle: first.answer ?? "Ready for your next prompt",
            tint: .done, actions: actions, until: until, iconBundleID: first.iconBundleID
        )
    }

    /// "Sakama stopped" with the reason, Open and (when typing works) Reply.
    public static func failed(_ item: IslandItem, until: Date) -> IslandBanner {
        var actions: [Action] = [.init(id: openAction, label: "Open", isPrimary: !item.canReply)]
        if item.canReply {
            actions.append(.init(id: replyAction, label: "Reply", symbol: "arrowshape.turn.up.left.fill", isPrimary: true))
        }
        return IslandBanner(id: finishedPrefix + item.id, symbol: "exclamationmark.triangle.fill", title: "\(item.title) stopped",
                            subtitle: item.detail ?? "Stopped by an error", tint: .failed, actions: actions, until: until,
                            iconBundleID: item.iconBundleID)
    }

    /// The session a finish banner is about, or nil for other banners.
    public var finishedItemID: String? { Self.finishedItemID(bannerID: id) }

    public static func finishedItemID(bannerID: String) -> String? {
        bannerID.hasPrefix(finishedPrefix) ? String(bannerID.dropFirst(finishedPrefix.count)) : nil
    }
}
