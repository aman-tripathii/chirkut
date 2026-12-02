import Foundation

/// A line diff of an edit, for the island's diff card.
public struct LineDiff: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case context
        case added
        case removed
    }

    public struct Line: Equatable, Sendable {
        public let kind: Kind
        public let text: String
    }

    public let path: String
    public let lines: [Line]

    public var added: Int { lines.filter { $0.kind == .added }.count }
    public var removed: Int { lines.filter { $0.kind == .removed }.count }

    /// Inputs past this many lines per side are not diffed line by line (cost is old x new);
    /// they show as a plain replacement instead.
    static let maxLinesForLCS = 400

    /// The diff of one Edit, Write or MultiEdit call, or nil for anything else.
    public static func from(toolName: String?, input: JSONValue?) -> LineDiff? {
        if let patch = CodexPatch.from(toolName: toolName, input: input), let first = patch.files.first {
            return LineDiff(path: first.path, lines: patch.lines)
        }
        guard let path = input?["file_path"]?.stringValue else { return nil }
        switch toolName {
        case "Edit":
            return LineDiff(path: path, lines: diff(
                old: input?["old_string"]?.stringValue ?? "", new: input?["new_string"]?.stringValue ?? ""
            ))
        case "Write":
            return LineDiff(path: path, lines: split(input?["content"]?.stringValue ?? "").map { Line(kind: .added, text: $0) })
        case "MultiEdit":
            guard case .array(let edits)? = input?["edits"] else { return nil }
            var lines: [Line] = []
            for edit in edits {
                lines += diff(old: edit["old_string"]?.stringValue ?? "", new: edit["new_string"]?.stringValue ?? "")
            }
            return LineDiff(path: path, lines: lines)
        default:
            return nil
        }
    }

    static func split(_ text: String) -> [String] {
        text.isEmpty ? [] : text.components(separatedBy: "\n")
    }

    /// Longest-common-subsequence line diff: unchanged lines stay context instead of showing as
    /// removed and re-added.
    static func diff(old: String, new: String) -> [Line] {
        let a = split(old), b = split(new)
        guard a.count <= maxLinesForLCS, b.count <= maxLinesForLCS else {
            return a.map { Line(kind: .removed, text: $0) } + b.map { Line(kind: .added, text: $0) }
        }
        // lengths[i][j] = LCS length of a[i...] and b[j...]
        var lengths = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        if !a.isEmpty && !b.isEmpty {
            for i in stride(from: a.count - 1, through: 0, by: -1) {
                for j in stride(from: b.count - 1, through: 0, by: -1) {
                    lengths[i][j] = a[i] == b[j] ? lengths[i + 1][j + 1] + 1 : max(lengths[i + 1][j], lengths[i][j + 1])
                }
            }
        }
        var lines: [Line] = []
        var i = 0, j = 0
        while i < a.count && j < b.count {
            if a[i] == b[j] {
                lines.append(Line(kind: .context, text: a[i])); i += 1; j += 1
            } else if lengths[i + 1][j] >= lengths[i][j + 1] {
                lines.append(Line(kind: .removed, text: a[i])); i += 1
            } else {
                lines.append(Line(kind: .added, text: b[j])); j += 1
            }
        }
        while i < a.count { lines.append(Line(kind: .removed, text: a[i])); i += 1 }
        while j < b.count { lines.append(Line(kind: .added, text: b[j])); j += 1 }
        return lines
    }
}
