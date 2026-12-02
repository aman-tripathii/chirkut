import Foundation

/// The questions in one AskUserQuestion call, and how to turn a selection into Claude Code's answer.
///
/// Input shape (Claude Code v2.1.326): `questions: [{question, header, options: [{label,
/// description}], multiSelect}]`, 1-4 questions of 2-4 options. The answer goes back as
/// `answers: {"<question text>": "<label>"}`, multi-select labels comma-separated
/// (docs/research/claude-code-hooks.md).
public struct AgentQuestionSet: Equatable, Sendable {
    public struct Option: Equatable, Sendable {
        public let label: String
        public let detail: String?
    }

    public struct Question: Equatable, Sendable {
        public let text: String
        public let header: String?
        public let options: [Option]
        public let allowsMultiple: Bool
    }

    public let questions: [Question]

    /// Parses an AskUserQuestion call; nil for anything else or a malformed input.
    public init?(_ envelope: HookEnvelope) {
        guard envelope.toolName == "AskUserQuestion",
              case .array(let items)? = envelope.toolInput?["questions"]
        else { return nil }
        var parsed: [Question] = []
        for item in items {
            guard let text = item["question"]?.stringValue,
                  case .array(let rawOptions)? = item["options"]
            else { return nil }
            let options = rawOptions.compactMap { option -> Option? in
                guard let label = option["label"]?.stringValue else { return nil }
                return Option(label: label, detail: option["description"]?.stringValue)
            }
            guard !options.isEmpty else { return nil }
            let multiple: Bool
            if case .bool(let value)? = item["multiSelect"] { multiple = value } else { multiple = false }
            parsed.append(Question(
                text: text, header: item["header"]?.stringValue, options: options, allowsMultiple: multiple
            ))
        }
        guard !parsed.isEmpty else { return nil }
        questions = parsed
    }

    /// One click answers it: a single single-choice question.
    public var answersOnFirstClick: Bool {
        questions.count == 1 && !questions[0].allowsMultiple
    }

    /// The answers map for `selections` (option indexes per question) and typed `custom` answers
    /// (question index -> text), or nil unless every question is answered: a typed answer wins
    /// for its question; otherwise exactly one option for single-choice, at least one for multi.
    public func answers(for selections: [[Int]], custom: [Int: String] = [:]) -> [String: String]? {
        var answers: [String: String] = [:]
        for (index, question) in questions.enumerated() {
            if let typed = custom[index]?.trimmingCharacters(in: .whitespacesAndNewlines), !typed.isEmpty {
                answers[question.text] = typed
                continue
            }
            guard selections.indices.contains(index) else { return nil }
            let indexes = Array(Set(selections[index])).sorted()
            guard !indexes.isEmpty,
                  question.allowsMultiple || indexes.count == 1,
                  indexes.allSatisfy({ question.options.indices.contains($0) })
            else { return nil }
            answers[question.text] = indexes.map { question.options[$0].label }.joined(separator: ", ")
        }
        return answers
    }

    /// The hook decision answering the call, or nil when the selection is incomplete. Shaped for
    /// the event that carried it: a PermissionRequest is allowed with the answers as
    /// `updatedInput`; a PreToolUse gets `permissionDecision: allow` with the same input.
    public func decision(for envelope: HookEnvelope, selections: [[Int]], custom: [Int: String] = [:]) -> HookDecision? {
        guard let answers = answers(for: selections, custom: custom),
              case .allowToolUse(let input)? = HookDecision.answering(envelope, with: answers)
        else { return nil }
        if envelope.hookEventName == "PermissionRequest" {
            return .allowPermission(updatedInput: input)
        }
        return .allowToolUse(updatedInput: input)
    }
}

/// An ExitPlanMode call: the plan Claude wants to start on.
public struct PlanReview: Equatable, Sendable {
    public let plan: String

    public init?(_ envelope: HookEnvelope) {
        guard envelope.toolName == "ExitPlanMode" else { return nil }
        plan = envelope.toolInput?["plan"]?.stringValue ?? ""
    }

    static let keepPlanningReason =
        "The user chose to keep planning in Chirkut. Ask what to change, then refine the plan."

    /// Approve: allow with the input unchanged. Whether Claude Code also wants its own confirmation
    /// is a live check (ROADMAP 1.5a); either way nothing starts without the user's click.
    /// The permission mode to continue in after approving, as Claude Code names them.
    public enum Mode: String, Sendable {
        case acceptEdits
        /// Claude Code's "default": ask before each edit.
        case askEachTime = "default"
    }

    /// Approve: on a PermissionRequest, allow and switch the session to `mode` with a
    /// `setMode` permission update (schema checked in Claude Code v2.1.326); on a PreToolUse,
    /// allow with the input unchanged.
    public func approve(_ envelope: HookEnvelope, mode: Mode? = nil) -> HookDecision {
        if envelope.hookEventName == "PermissionRequest" {
            guard let mode else { return .allowPermission() }
            return .allowPermission(updatedPermissions: .array([.object([
                "type": .string("setMode"),
                "mode": .string(mode.rawValue),
                "destination": .string("session"),
            ])]))
        }
        return .allowToolUse(updatedInput: envelope.toolInput ?? .object([:]))
    }

    /// Keep planning: deny with a reason Claude reads, so it stays in plan mode and asks.
    public func keepPlanning(_ envelope: HookEnvelope) -> HookDecision {
        if envelope.hookEventName == "PermissionRequest" {
            return .denyPermission(message: Self.keepPlanningReason)
        }
        return .denyToolUse(reason: Self.keepPlanningReason)
    }
}
