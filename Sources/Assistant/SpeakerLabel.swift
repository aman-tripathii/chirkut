import Foundation

/// A small model sometimes starts its answer with a speaker label, "Chirkut: …", as in a script.
/// Spoken aloud it sounds as if Chirkut calls the person "Chirkut", and once one answer has it,
/// every later one copies it (seen 2026-12-10: 12 of 12 answers in a chat). Removed before the
/// answer is shown, spoken or kept.
public enum SpeakerLabel {
    /// "Chirkut:", "**Chirkut:**", "Chirkut -", "चिरकुट:", "Assistant:" at the very start.
    static let pattern = #"^\s*(?:\*\*)?(?:chirkut|chirkoot|चिरकुट|assistant)(?:\*\*)?\s*[:：\-–—]\s*(?:\*\*)?\s*"#

    public static func removed(_ text: String) -> String {
        if let range = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
            return String(text[range.upperBound...])
        }
        // While streaming: what has arrived so far could still become a label. Show nothing yet.
        let start = text.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: "*", with: "")
        if !start.isEmpty, ["chirkut:", "चिरकुट:", "assistant:"].contains(where: { $0.hasPrefix(start) }) { return "" }
        return text
    }
}
