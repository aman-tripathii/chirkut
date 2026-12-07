import Foundation

/// Which coding agent a hook event came from. `chirkut-hook --agent codex` tags Codex's events;
/// untagged events are Claude Code's (the original wire, unchanged).
public enum AgentKind: String, Sendable, CaseIterable {
    case claude
    case codex
    /// Kiro CLI (and Kiro IDE projects): approvals through its PermissionRequest hook.
    case kiro
    /// Cursor's own agent: sessions and their state only (its hooks cannot tell which commands
    /// Cursor would ask about, so approvals stay in Cursor).
    case cursor
    /// GitHub Copilot: its CLI and VS Code's agent share one hooks folder. Sessions and their state
    /// only (its permission hook fires before Copilot's own rules, so it would ask about everything).
    case copilot

    public var displayName: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .kiro: "Kiro"
        case .cursor: "Cursor"
        case .copilot: "GitHub Copilot"
        }
    }

    /// Whether the New session launcher offers it (flags verified for these two only).
    public var canStartFromNotch: Bool { self == .claude || self == .codex }

    /// Whether the notch can answer this agent's permission prompts.
    public var answersPermissions: Bool { self != .cursor && self != .copilot }
}

/// Codex edits files with `apply_patch`, whose input is one patch text:
///
///     *** Begin Patch
///     *** Update File: src/a.swift
///     @@
///     -old
///     +new
///     *** End Patch
///
/// Format read from the Codex source (codex-rs/apply-patch), v0.169.
public struct CodexPatch: Equatable, Sendable {
    public enum Action: String, Equatable, Sendable {
        case add = "Add"
        case update = "Update"
        case delete = "Delete"
    }

    public struct File: Equatable, Sendable {
        public let action: Action
        public let path: String
    }

    public let files: [File]
    public let lines: [LineDiff.Line]

    public var added: Int { lines.filter { $0.kind == .added }.count }
    public var removed: Int { lines.filter { $0.kind == .removed }.count }

    /// Nil when the text has no file headers (not a patch).
    public init?(_ text: String) {
        var files: [File] = []
        var lines: [LineDiff.Line] = []
        for raw in text.components(separatedBy: "\n") {
            if raw.hasPrefix("*** ") {
                for action in [Action.add, .update, .delete] {
                    let header = "*** \(action.rawValue) File: "
                    if raw.hasPrefix(header) {
                        files.append(File(action: action, path: String(raw.dropFirst(header.count))))
                    }
                }
                continue
            }
            guard !files.isEmpty, !raw.hasPrefix("@@") else { continue }
            if raw.hasPrefix("+") {
                lines.append(.init(kind: .added, text: String(raw.dropFirst())))
            } else if raw.hasPrefix("-") {
                lines.append(.init(kind: .removed, text: String(raw.dropFirst())))
            } else if raw.hasPrefix(" ") {
                lines.append(.init(kind: .context, text: String(raw.dropFirst())))
            }
        }
        guard !files.isEmpty else { return nil }
        self.files = files
        self.lines = lines
    }

    /// The patch carried by an `apply_patch` call's input.
    public static func from(toolName: String?, input: JSONValue?) -> CodexPatch? {
        guard toolName == "apply_patch", let text = input?["command"]?.stringValue ?? input?["input"]?.stringValue
        else { return nil }
        return CodexPatch(text)
    }
}
