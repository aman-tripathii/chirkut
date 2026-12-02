import Foundation

/// What an approval card shows for one permission request: a headline, the exact thing being
/// approved, and why it is risky (if it is).
public struct ApprovalSummary: Equatable, Sendable {
    public let headline: String
    public let body: String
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
