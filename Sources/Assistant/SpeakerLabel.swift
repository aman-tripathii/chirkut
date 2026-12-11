import Foundation

/// A small model sometimes starts its answer with a speaker label, "Chirkut: …", as in a script.
/// Spoken aloud it sounds as if Chirkut calls the person "Chirkut", and once one answer has it,
/// every later one copies it (seen 2026-12-10: 12 of 12 answers in a chat). Removed before the
/// answer is shown, spoken or kept.
public enum SpeakerLabel {
    /// "Chirkut:", "**Chirkut:**", "Chirkut -", "चिरकुट:", "Assistant:" at the very start.
    static let pattern = #"^\s*(?:\*\*)?(?:chirkut|chirkoot|चिरकुट|assistant)(?:\*\*)?\s*[:：\-–—]\s*(?:\*\*)?\s*"#

    public static func removed(_ text: String) -> String {
        let text = ThinkTags.answer(text)
        if let range = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
            return String(text[range.upperBound...])
        }
        // While streaming: what has arrived so far could still become a label. Show nothing yet.
        let start = text.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: "*", with: "")
        if !start.isEmpty, ["chirkut:", "चिरकुट:", "assistant:"].contains(where: { $0.hasPrefix(start) }) { return "" }
        return text
    }
}

/// Some small local models think in the open even with reasoning off: they write a draft, then
/// "</think>", then the answer (LFM3 1.7B, seen in the owner's chats 2026-12-11: the tag and the
/// draft were shown and spoken). Only what follows the last "</think>" is the answer; a
/// "<think>" block still open while streaming shows nothing yet.
public enum ThinkTags {
    public static func answer(_ text: String) -> String {
        var out = text
        if let close = out.range(of: "</think>", options: [.backwards, .caseInsensitive]) { out = String(out[close.upperBound...]) }
        if let open = out.range(of: "<think>", options: .caseInsensitive) { out = String(out[..<open.lowerBound]) }
        return out.hasPrefix("\n") || out.hasPrefix(" ") ? String(out.drop { $0 == "\n" || $0 == " " }) : out
    }
}
