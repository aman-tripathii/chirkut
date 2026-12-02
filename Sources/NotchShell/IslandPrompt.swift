import Foundation

/// Something the island asks the user, with buttons. Agent-agnostic: the app maps permission
/// requests (and later other questions) onto prompts.
public struct IslandPrompt: Identifiable, Equatable, Sendable {
    public struct Action: Identifiable, Equatable, Sendable {
        public enum Role: Equatable, Sendable {
            case primary
            case destructive
            case normal
            /// Visually quiet, placed apart from the others.
            case secondary
        }

        public let id: String
        public let label: String
        public let role: Role

        public init(id: String, label: String, role: Role) {
            self.id = id
            self.label = label
            self.role = role
        }
    }

    public let id: String
    public let title: String
    public let headline: String
    /// Shown monospaced: the command, or the path and a short diff.
    public let body: String
    /// When set, the card shows a warning badge with this reason.
    public let warning: String?
    public let actions: [Action]

    public init(
        id: String, title: String, headline: String, body: String, warning: String?, actions: [Action]
    ) {
        self.id = id
        self.title = title
        self.headline = headline
        self.body = body
        self.warning = warning
        self.actions = actions
    }
}
