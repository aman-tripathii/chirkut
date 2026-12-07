import Foundation

/// Starting a coding agent from the island: the shell command typed into a new terminal window.
///
/// Uses each agent's own worktree support, verified from their help output on 2026-12-02:
/// Claude Code 2.1.334 `-w, --worktree [name]` and `-n, --name <name>`; Codex 0.169
/// `-C, --cd <DIR>` and `--worktree`. Chirkut never runs git itself.
public struct NewSession: Equatable, Sendable {
    public let agent: AgentKind
    public let folder: String
    public let worktree: Bool
    public let prompt: String

    public init(agent: AgentKind, folder: String, worktree: Bool, prompt: String) {
        self.agent = agent
        self.folder = folder
        self.worktree = worktree
        self.prompt = prompt
    }

    /// The command, every value single-quoted for the shell.
    public func command(now: Date = Date()) -> String {
        let text = Self.cleanPrompt(prompt)
        switch agent {
        case .claude:
            var parts = ["cd", Self.shellQuote(folder), "&&", "claude"]
            if worktree {
                // Always named: with a bare --worktree, Claude would read the prompt as the name.
                parts += ["--worktree", Self.shellQuote(Self.worktreeName(from: text, now: now))]
            }
            if !text.isEmpty { parts.append(Self.shellQuote(text)) }
            return parts.joined(separator: " ")
        case .codex:
            var parts = ["codex", "--cd", Self.shellQuote(folder)]
            if worktree { parts.append("--worktree") }
            if !text.isEmpty { parts.append(Self.shellQuote(text)) }
            return parts.joined(separator: " ")
        case .kiro, .cursor, .copilot:
            // Not started from the notch (AgentKind.canStartFromNotch); just open the folder.
            return ["cd", Self.shellQuote(folder)].joined(separator: " ")
        }
    }

    /// One line, no leading dashes (a prompt starting with "-" would read as a flag).
    static func cleanPrompt(_ prompt: String) -> String {
        let oneLine = prompt.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return String(oneLine.drop { $0 == "-" || $0 == " " })
    }

    /// A branch-safe name: a few words of the prompt, or the time.
    static func worktreeName(from prompt: String, now: Date) -> String {
        let cleaned = String(prompt.lowercased().map { ($0.isLetter || $0.isNumber) && $0.isASCII ? $0 : " " })
        let words = cleaned.split(separator: " ").prefix(4).map(String.init).joined(separator: "-")
        if !words.isEmpty { return String(words.prefix(40)) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMdd-HHmm"
        return "chirkut-\(formatter.string(from: now))"
    }

    public static func shellQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

extension TerminalScripts {
    /// AppleScript that opens a new window in Terminal or iTerm and types `command` into it.
    public static func newWindowScript(iTerm: Bool, command: String) -> String {
        let line = quote(singleLine(command))
        if iTerm {
            return """
            tell application "iTerm2"
                activate
                set w to (create window with default profile)
                tell current session of w to write text \(line)
            end tell
            return true
            """
        }
        return """
        tell application "Terminal"
            activate
            do script \(line)
        end tell
        return true
        """
    }
}
