import Foundation

/// Phase 8, slice 8.1: a job started by voice says how it is going, one short line at most every 20 seconds, and is
/// otherwise quiet. The line is the last action that worked, in the past tense ("Clicked Save Draft"). Failed actions
/// are not said: the job's answer reports what went wrong.
public struct JobProgressVoice {
    /// The least time between two spoken lines; the read-back that starts the job counts as the first.
    public static let gap: TimeInterval = 20

    private var lastSpoken: Date

    public init(started: Date) { lastSpoken = started }

    /// The line to say now for an action that finished, or nil to stay quiet.
    public mutating func line(for summary: String, ok: Bool, at now: Date) -> String? {
        guard ok, now.timeIntervalSince(lastSpoken) >= Self.gap else { return nil }
        lastSpoken = now
        return Self.spoken(summary)
    }

    /// An action's card text ("Click the button “Save Draft” in Suite Desk") as a few spoken words ("Clicked Save Draft.").
    public static func spoken(_ summary: String) -> String {
        let text = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        let quoted = Self.quoted(text)
        // The app the action was in: "… in Suite Desk", before any ": value".
        let app = text.components(separatedBy: ": ").first.flatMap { head -> String? in
            guard let range = head.range(of: " in ", options: .backwards) else { return nil }
            let name = head[range.upperBound...].trimmingCharacters(in: .whitespaces)
            return name.isEmpty || name.count > 30 ? nil : name
        }
        let line: String
        if lower.hasPrefix("click") || lower.hasPrefix("press") {
            line = quoted.map { "Clicked \($0)" } ?? "Clicked"
        } else if lower.hasPrefix("replace the text of") || lower.hasPrefix("type into") || lower.hasPrefix("set ") {
            line = quoted.map { "Filled in \($0)" } ?? "Filled in a field"
        } else if lower.hasPrefix("choose ") {
            // "Choose Desk > Archive All in Suite Desk": the item, not the menu path.
            let path = String(text.dropFirst(7)).components(separatedBy: " in ").first ?? ""
            line = "Chose " + (path.components(separatedBy: ">").last?.trimmingCharacters(in: .whitespaces) ?? path)
        } else if lower.hasPrefix("type ") {
            line = "Typed" + (app.map { " in \($0)" } ?? "")
        } else if lower.hasPrefix("open ") {
            line = "Opened " + (quoted ?? String(text.dropFirst(5)).components(separatedBy: " in ").first ?? "it")
        } else if lower.hasPrefix("drag") {
            line = quoted.map { "Moved \($0)" } ?? "Moved it"
        } else {
            line = "One more step done"
        }
        // Short enough to say in passing.
        let words = line.split(separator: " ")
        let short = words.count > 8 ? words.prefix(8).joined(separator: " ") + "…" : line
        return short.hasSuffix("…") ? short : short + "."
    }

    /// The first “quoted” name, cut to 30 characters.
    static func quoted(_ text: String) -> String? {
        guard let open = text.firstIndex(of: "\u{201C}"), let close = text[text.index(after: open)...].firstIndex(of: "\u{201D}") else { return nil }
        let name = text[text.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        guard name.count > 30 else { return name }
        // Cut at a word, not inside one.
        let head = name.prefix(30)
        return (head.lastIndex(of: " ").map { String(head[..<$0]) } ?? String(head)) + "…"
    }
}

/// Where a running job's finished actions are reported, for the voice that says its progress.
@MainActor
public enum JobActivity {
    /// An action of a job finished: its card text, and whether it worked.
    public static var onAction: ((_ summary: String, _ ok: Bool) -> Void)?
}
