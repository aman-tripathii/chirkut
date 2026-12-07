import Foundation

/// Something the island asks the user, with buttons. Agent-agnostic: the app maps permission
/// requests, questions and plans onto prompts.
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
        /// Enabled only once every choice group has a selection.
        public let needsCompleteSelection: Bool
        /// Enabled only once the whole body has been shown (see `IslandPrompt.gatedUntilShown`).
        public let needsFullView: Bool

        public init(id: String, label: String, role: Role, needsCompleteSelection: Bool = false, needsFullView: Bool = false) {
            self.id = id
            self.label = label
            self.role = role
            self.needsCompleteSelection = needsCompleteSelection
            self.needsFullView = needsFullView
        }
    }

    /// One question with options to pick.
    public struct ChoiceGroup: Equatable, Sendable {
        public struct Option: Equatable, Sendable {
            public let label: String
            public let detail: String?

            public init(label: String, detail: String?) {
                self.label = label
                self.detail = detail
            }
        }

        public let text: String
        public let options: [Option]
        public let allowsMultiple: Bool

        public init(text: String, options: [Option], allowsMultiple: Bool) {
            self.text = text
            self.options = options
            self.allowsMultiple = allowsMultiple
        }
    }

    public enum Layout: Equatable, Sendable {
        /// A short monospaced body (a command or a diff).
        case standard
        /// A long scrollable body (a plan).
        case long
        /// Choice groups instead of a body.
        case choices
    }

    public let id: String
    public let title: String
    public let headline: String
    public let body: String
    /// When set, the card shows a warning badge with this reason.
    public let warning: String?
    public let choices: [ChoiceGroup]
    public let actions: [Action]
    public let layout: Layout
    /// When set, picking an option in a single single-choice group fires this action at once.
    public let actionOnPick: String?
    /// The card's state colour (docs/DESIGN.md: a thin edge and the dot, never a fill).
    public enum Tint: Equatable, Sendable { case approval, question }
    public var tint: Tint = .approval
    /// From a muted project: the card waits without opening the island.
    public var muted = false
    /// The item (session) the request came from, so the Agents tab can show its steps beside it.
    public var itemID: String?
    /// When the card hands back to the agent's own dialog; drawn as a countdown bar.
    public var expiresAt: Date?

    /// The body is too long to read on the card: actions marked `needsFullView` stay disabled
    /// until the user opens it in full. Nothing gets approved unseen.
    public let gatedUntilShown: Bool

    public init(
        id: String, title: String, headline: String, body: String = "", warning: String? = nil,
        choices: [ChoiceGroup] = [], actions: [Action], layout: Layout = .standard,
        actionOnPick: String? = nil,
        gatedUntilShown: Bool = false
    ) {
        self.gatedUntilShown = gatedUntilShown
        self.id = id
        self.title = title
        self.headline = headline
        self.body = body
        self.warning = warning
        self.choices = choices
        self.actions = actions
        self.layout = layout
        self.actionOnPick = actionOnPick
    }

    /// Card height for this prompt; a gated body opened in full gets the tall size.
    public func height(shownInFull: Bool) -> CGFloat {
        if gatedUntilShown && shownInFull { return 250 }
        return height
    }

    /// Card height for this prompt.
    public var height: CGFloat {
        switch layout {
        case .standard: 178
        case .long: 250
        case .choices: min(340, 72 + CGFloat(choices.count) * 92)
        }
    }

    /// True when every group has a selected option or a typed "Other" answer.
    public func isComplete(_ selections: [[Int]], custom: [Int: String] = [:]) -> Bool {
        choices.indices.allSatisfy { group in
            let picked = selections.indices.contains(group) && !selections[group].isEmpty
            let typed = !(custom[group] ?? "").trimmingCharacters(in: .whitespaces).isEmpty
            return picked || typed
        }
    }

    /// The selections after tapping `option` in `group`: single-choice replaces, multi toggles.
    public func toggling(_ selections: [[Int]], group: Int, option: Int) -> [[Int]] {
        guard choices.indices.contains(group), choices[group].options.indices.contains(option) else {
            return selections
        }
        var updated = selections.count == choices.count ? selections : Array(repeating: [], count: choices.count)
        if choices[group].allowsMultiple {
            if let index = updated[group].firstIndex(of: option) {
                updated[group].remove(at: index)
            } else {
                updated[group].append(option)
                updated[group].sort()
            }
        } else {
            updated[group] = [option]
        }
        return updated
    }
}
