import Foundation

/// What Chirkut answers to a Claude Code hook, encoded in the exact shape Claude Code validates.
///
/// Schemas verified against the docs and the v2.1.326 binary (docs/research/claude-code-hooks.md).
/// "No decision" is not a case here: it is the absence of output, which `chirkut-hook` produces by
/// printing nothing and exiting 0, so Claude Code shows its own dialog.
public enum HookDecision: Equatable, Sendable {
    /// `PermissionRequest` → allow. `updatedPermissions` makes it "always allow".
    case allowPermission(updatedInput: JSONValue? = nil, updatedPermissions: JSONValue? = nil)
    /// `PermissionRequest` → deny. `interrupt` stops Claude's turn.
    case denyPermission(message: String? = nil, interrupt: Bool = false)
    /// `PreToolUse` → allow with a replaced input (how AskUserQuestion and ExitPlanMode get answers).
    case allowToolUse(updatedInput: JSONValue)
    /// `PreToolUse` → deny with a reason shown to Claude.
    case denyToolUse(reason: String)

    public var allows: Bool {
        switch self {
        case .allowPermission, .allowToolUse: true
        case .denyPermission, .denyToolUse: false
        }
    }

    /// The JSON object `chirkut-hook` prints on stdout.
    public var output: JSONValue {
        let specific: [String: JSONValue]
        switch self {
        case .allowPermission(let updatedInput, let updatedPermissions):
            var decision: [String: JSONValue] = ["behavior": .string("allow")]
            if let updatedInput { decision["updatedInput"] = updatedInput }
            if let updatedPermissions { decision["updatedPermissions"] = updatedPermissions }
            specific = [
                "hookEventName": .string("PermissionRequest"),
                "decision": .object(decision),
            ]
        case .denyPermission(let message, let interrupt):
            var decision: [String: JSONValue] = ["behavior": .string("deny")]
            if let message { decision["message"] = .string(message) }
            if interrupt { decision["interrupt"] = .bool(true) }
            specific = [
                "hookEventName": .string("PermissionRequest"),
                "decision": .object(decision),
            ]
        case .allowToolUse(let updatedInput):
            specific = [
                "hookEventName": .string("PreToolUse"),
                "permissionDecision": .string("allow"),
                "updatedInput": updatedInput,
            ]
        case .denyToolUse(let reason):
            specific = [
                "hookEventName": .string("PreToolUse"),
                "permissionDecision": .string("deny"),
                "permissionDecisionReason": .string(reason),
            ]
        }
        return .object(["hookSpecificOutput": .object(specific)])
    }

    /// Encoded bytes for stdout, with stable key order so output is reproducible.
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(output)
    }

    /// Answers an AskUserQuestion call: the original input plus
    /// `"answers": {"<question text>": "<answer>"}`. Multi-select answers are comma-separated.
    ///
    /// Returns nil when the envelope is not an AskUserQuestion call with an object input, so the
    /// caller falls back to no decision instead of sending a malformed answer.
    public static func answering(
        _ envelope: HookEnvelope,
        with answers: [String: String]
    ) -> HookDecision? {
        guard envelope.toolName == "AskUserQuestion",
              case .object(var input) = envelope.toolInput
        else { return nil }
        input["answers"] = .object(answers.mapValues(JSONValue.string))
        return .allowToolUse(updatedInput: .object(input))
    }

    /// The decision reshaped for `agent`, or nil when that agent cannot take it.
    ///
    /// Codex (v0.169, codex-rs/hooks output_parser.rs) accepts only allow or deny on
    /// PermissionRequest: `updatedInput`, `updatedPermissions` or `interrupt: true` make the whole
    /// reply invalid. So Codex gets a bare allow or deny, and never a PreToolUse rewrite.
    public func compatible(with agent: AgentKind) -> HookDecision? {
        switch agent {
        case .claude:
            return self
        case .codex, .kiro:
            // Allow or deny only: no "always" rules, no rewritten input.
            switch self {
            case .allowPermission:
                return .allowPermission()
            case .denyPermission(let message, _):
                return .denyPermission(message: message ?? "Denied from Chirkut")
            case .allowToolUse, .denyToolUse:
                return nil
            }
        case .cursor, .copilot:
            return nil
        }
    }
}
