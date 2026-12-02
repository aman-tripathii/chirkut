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

    public init(id: String, symbol: String, title: String, subtitle: String, tint: Tint = .neutral,
                actions: [Action] = [], until: Date) {
        self.id = id; self.symbol = symbol; self.title = title; self.subtitle = subtitle
        self.tint = tint; self.actions = actions; self.until = until
    }
}
