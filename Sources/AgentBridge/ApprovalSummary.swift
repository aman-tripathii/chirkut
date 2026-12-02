import Foundation

/// What an approval card shows for one permission request: a headline, the exact thing being
/// approved, and why it is risky (if it is).
public struct ApprovalSummary: Equatable, Sendable {
    public let headline: String
    public private(set) var body: String
    /// A short reason, e.g. "deletes files", when the request deserves a second look. Display
    /// only: it never approves or blocks anything.
    public let risk: String?

    static let maxDiffLines = 3
    static let maxBodyCharacters = 600

    public init(_ envelope: HookEnvelope) {
        let input = envelope.toolInput
        let tool = envelope.toolName ?? "a tool"

        switch tool {
        case "Bash":
            headline = "Run command"
            body = input?["command"]?.stringValue ?? ""
        case "Edit", "MultiEdit":
            headline = "Edit file"
            let path = input?["file_path"]?.stringValue ?? ""
            let old = Self.lines(input?["old_string"]?.stringValue, prefix: "- ")
            let new = Self.lines(input?["new_string"]?.stringValue, prefix: "+ ")
            body = ([path] + old + new).joined(separator: "\n")
        case "Write":
            headline = "Write file"
            let path = input?["file_path"]?.stringValue ?? ""
            body = ([path] + Self.lines(input?["content"]?.stringValue, prefix: "")).joined(separator: "\n")
        case "apply_patch":
            // Codex's file edits: which files, then the first changed lines.
            if let patch = CodexPatch.from(toolName: tool, input: input) {
                headline = patch.files.count == 1 ? "Edit file" : "Edit \(patch.files.count) files"
                let files = patch.files.map { "\($0.action.rawValue): \($0.path)" }
                let changed = patch.lines.filter { $0.kind != .context }.prefix(Self.maxDiffLines)
                    .map { ($0.kind == .added ? "+ " : "- ") + $0.text }
                body = (files + changed).joined(separator: "\n")
            } else {
                headline = "Edit files"
                body = input?["command"]?.stringValue ?? ""
            }
        case "write_stdin":
            headline = "Type into a running command"
            body = input?["chars"]?.stringValue ?? ""
        case "request_permissions":
            headline = "Grant more access"
            body = input?["reason"]?.stringValue ?? (input.map(Self.compactJSON) ?? "")
        default:
            if tool.hasPrefix("mcp__") {
                let parts = tool.split(separator: "_", omittingEmptySubsequences: true)
                headline = parts.count >= 3 ? "Use \(parts[1]) · \(parts[2...].joined(separator: "_"))" : "Use \(tool)"
            } else {
                headline = "Use \(tool)"
            }
            body = input.map(Self.compactJSON) ?? ""
        }
        risk = RiskClassifier.assess(toolName: envelope.toolName, input: input)
        body = Self.revealControls(body)
    }

    /// Shows control characters instead of letting them hide text: ESC becomes ␛, other C0
    /// characters their Control Pictures (U+2400...), DEL ␡. Newlines and tabs stay as they are.
    public static func revealControls(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x0A, 0x09: out.append(scalar)
            case 0x00..<0x20: out.append(Unicode.Scalar(0x2400 + scalar.value)!)
            case 0x7F: out.append(Unicode.Scalar(0x2421)!)
            default: out.append(scalar)
            }
        }
        return String(out)
    }

    /// True when the body is too long to read in full on the card at its normal size (the open
    /// island's card shows about 12 wrapped lines of the command font).
    public var needsFullView: Bool {
        body.count > 600 || body.split(separator: "\n", omittingEmptySubsequences: false).count > 10
    }

    private static func lines(_ text: String?, prefix: String) -> [String] {
        guard let text, !text.isEmpty else { return [] }
        let all = text.split(separator: "\n", omittingEmptySubsequences: false)
        var shown = all.prefix(maxDiffLines).map { prefix + $0 }
        if all.count > maxDiffLines { shown.append("\(prefix)… \(all.count - maxDiffLines) more lines") }
        return shown
    }

    private static func compactJSON(_ value: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value) else { return "" }
        let text = String(decoding: data, as: UTF8.self)
        return text.count > maxBodyCharacters ? String(text.prefix(maxBodyCharacters)) + "…" : text
    }
}

/// Flags requests that deserve a second look. Highlighting only; never a gate.
public enum RiskClassifier {
    private struct Rule {
        let pattern: String
        let reason: String
    }

    private static let commandRules: [Rule] = [
        Rule(pattern: #"\brm\s+(-[A-Za-z]*[rRf][A-Za-z]*\s+|--recursive|--force)"#, reason: "deletes files"),
        // `(\s|$)`, not `\b`: a hyphen is a word boundary, so `\b` also matched `git push-x`.
        Rule(pattern: #"\bgit\s+push(\s|$)"#, reason: "pushes code"),
        Rule(pattern: #"\bgit\s+reset\s+--hard\b"#, reason: "discards changes"),
        Rule(pattern: #"\bgit\s+clean\s+-[A-Za-z]*f"#, reason: "deletes untracked files"),
        Rule(pattern: #"\bgit\s+(checkout|restore)\s+(--\s+)?\.(\s|$)"#, reason: "discards changes"),
        Rule(pattern: #"\bgit\s+branch\s+-D\b"#, reason: "deletes a branch"),
        Rule(pattern: #"\bsudo\b"#, reason: "runs as administrator"),
        Rule(pattern: #"\bchmod\s+(-R\b|777\b)|\bchown\b"#, reason: "changes permissions"),
        Rule(pattern: #"\bmkfs\b|\bdd\s+if=|>\s*/dev/(sd|disk|rdisk)"#, reason: "writes to a disk"),
        Rule(pattern: #"\b(shutdown|reboot|halt)\b"#, reason: "restarts the Mac"),
        Rule(pattern: #"(?i)\b(drop|truncate)\s+(table|database|schema)\b|\bdelete\s+from\b"#, reason: "deletes data"),
        Rule(pattern: #"\b(curl|wget)\b[^|;&]*\|\s*(sudo\s+)?(sh|bash|zsh)\b"#, reason: "runs a downloaded script"),
        Rule(pattern: #"\b(npm|pnpm|yarn)\s+publish\b|\bgh\s+release\s+create\b"#, reason: "publishes a release"),
        Rule(pattern: #"\b(terraform|tofu)\s+(apply|destroy)\b|\bkubectl\s+delete\b|\bsupabase\s+db\s+(push|reset)\b"#, reason: "changes infrastructure"),
        Rule(pattern: #"\bdocker\s+(system\s+prune|rmi?\b)"#, reason: "deletes containers or images"),
        Rule(pattern: #":\(\)\s*\{"#, reason: "fork bomb"),
    ]

    private static let pathRules: [Rule] = [
        Rule(pattern: #"(^|/)\.env(\.|$)|/\.ssh/|/\.aws/|/\.gnupg/|\.pem$|id_(rsa|ed25519)"#, reason: "touches secrets"),
    ]

    public static func assess(toolName: String?, input: JSONValue?) -> String? {
        switch toolName {
        case "Bash":
            return firstMatch(in: input?["command"]?.stringValue, rules: commandRules)
        case "Edit", "MultiEdit", "Write", "NotebookEdit":
            return firstMatch(in: input?["file_path"]?.stringValue, rules: pathRules)
        default:
            return nil
        }
    }

    private static func firstMatch(in text: String?, rules: [Rule]) -> String? {
        guard let text, !text.isEmpty else { return nil }
        for rule in rules {
            if let regex = try? Regex(rule.pattern), text.contains(regex) { return rule.reason }
        }
        return nil
    }
}
