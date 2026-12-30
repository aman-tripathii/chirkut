import Foundation

/// Short, human labels for what an agent just did, from a tool call: "Edited Auth.swift +12 −3",
/// "Ran npm test", "Read package.json". Shown on the session row while it works. Never what an
/// approval shows: that card has the command itself.
public enum StepDescriber {
    static let maxLength = 60

    public static func describe(toolName: String?, input: JSONValue?) -> String? {
        guard let tool = toolName else { return nil }
        let label: String?
        switch tool {
        case "Read":
            label = file(input).map { "Read \($0)" }
        case "Edit":
            label = file(input).map { name in
                let added = lineCount(input?["new_string"]?.stringValue)
                let removed = lineCount(input?["old_string"]?.stringValue)
                return "Edited \(name) +\(added) \u{2212}\(removed)"
            }
        case "MultiEdit":
            label = file(input).map { "Edited \($0)" }
        case "Write":
            label = file(input).map { "Wrote \($0) +\(lineCount(input?["content"]?.stringValue))" }
        case "NotebookEdit":
            label = (input?["notebook_path"]?.stringValue).map { "Edited \(URL(fileURLWithPath: $0).lastPathComponent)" }
        case "Bash":
            label = said(input) ?? (input?["command"]?.stringValue).map { "Ran \(command($0))" }
        case "Grep":
            label = (input?["pattern"]?.stringValue).map { "Searched \u{201C}\($0)\u{201D}" }
        case "Glob":
            label = (input?["pattern"]?.stringValue).map { "Listed \($0)" }
        case "WebFetch":
            label = (input?["url"]?.stringValue).flatMap { URL(string: $0)?.host }.map { "Fetched \($0)" }
        case "WebSearch":
            label = (input?["query"]?.stringValue).map { "Searched the web for \u{201C}\($0)\u{201D}" }
        case "Task", "Agent":
            label = (input?["description"]?.stringValue).map { "Started a subagent: \($0)" } ?? "Started a subagent"
        case "TodoWrite":
            label = "Updated the plan"
        case "apply_patch":
            label = CodexPatch.from(toolName: tool, input: input).map { patch in
                patch.files.count == 1
                    ? "Edited \(URL(fileURLWithPath: patch.files[0].path).lastPathComponent) +\(patch.added) \u{2212}\(patch.removed)"
                    : "Edited \(patch.files.count) files +\(patch.added) \u{2212}\(patch.removed)"
            } ?? "Edited files"
        case "AskUserQuestion", "ExitPlanMode":
            label = nil
        default:
            if tool.hasPrefix("mcp__") {
                let parts = tool.split(separator: "_", omittingEmptySubsequences: true)
                label = parts.count >= 2 ? "Used \(parts[1])" : "Used a tool"
            } else {
                label = "Used \(tool)"
            }
        }
        return label.map(truncate)
    }

    private static func file(_ input: JSONValue?) -> String? {
        input?["file_path"]?.stringValue.map { URL(fileURLWithPath: $0).lastPathComponent }
    }

    static func lineCount(_ text: String?) -> Int {
        guard let text, !text.isEmpty else { return 0 }
        return text.split(separator: "\n", omittingEmptySubsequences: false).count
    }

    /// The agent's own words for the command ("Check the pull request state"), when it sent any.
    private static func said(_ input: JSONValue?) -> String? {
        let text = input?["description"]?.stringValue.map(firstLine) ?? ""
        return text.isEmpty ? nil : text
    }

    /// The first part of a command that does something: moving to a folder, setting variables and
    /// comments come before the point, and variables can hold what should not be on screen.
    static func command(_ text: String) -> String {
        let value = #"(?:"[^"]*"|'[^']*'|\$\([^)]*\)|[^\s;&"'$]|\$(?!\())*"#
        let setup = #"^(?:cd\s+(?:"[^"]*"|'[^']*'|[^\s;&]+)|set\s+[-+]\w+(?:\s+pipefail)?|(?:export\s+)?[A-Za-z_]\w*="# + value + #")\s*(?:&&|;|$)\s*"#
        let variable = #"^[A-Za-z_]\w*="# + value + #"\s+(?=\S)"#
        for line in text.split(separator: "\n") {
            var rest = line.trimmingCharacters(in: .whitespaces)
            while let range = rest.range(of: setup, options: .regularExpression)
                ?? rest.range(of: variable, options: .regularExpression), !range.isEmpty {
                rest.removeSubrange(range)
            }
            if !rest.isEmpty, !rest.hasPrefix("#") { return rest }
        }
        return firstLine(text)
    }

    private static func firstLine(_ text: String) -> String {
        text.split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? text
    }

    private static func truncate(_ text: String) -> String {
        text.count > maxLength ? String(text.prefix(maxLength - 1)) + "…" : text
    }
}
