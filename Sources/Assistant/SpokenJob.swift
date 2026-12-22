import Foundation

/// Phase 8, slice 8.1: a job started by voice. What was said becomes the typed form ("job: …", "done when: …"),
/// and one sentence reads the goal back before it starts.
///
/// Only an unmistakable start counts: a verb that asks for a job ("start a job to …", "new job: …", "do this as a
/// job: …"), or "job" first with a pause mark after it ("Job, fill the form …"). "Job interview tomorrow at 5" is an
/// ordinary request. A spoken check ("… done when Suite Desk shows Saved") becomes the job's done-when line, so the
/// screen check can confirm it (without one, bench run 7's check confirmed 0 of 90 jobs).
public enum SpokenJob {
    /// What is left after the words that asked for a job; nil when this was not a request for one.
    static func body(_ heard: String) -> String? {
        let text = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        let patterns = [
            // A verb that asks for a job: "start a job to …", "run a new job: …", "do this as a job …".
            #"^(?:(?:ok(?:ay)?|please|hey chirkut)[,.!]?\s+)*(?:start|begin|run|do|make|create)\s+(?:(?:this|that|it)\s+as\s+)?(?:a\s+)?(?:new\s+|background\s+)?job\b[\s,:;.\-–—]*(?:(?:to|that|for)\b\s*)?(.+)$"#,
            #"^(?:(?:ok(?:ay)?|please|hey chirkut)[,.!]?\s+)*new\s+job\b[\s,:;.\-–—]*(?:(?:to|that|for)\b\s*)?(.+)$"#,
            // "job" first with a pause mark after it, as the transcriber writes a spoken pause.
            #"^(?:(?:ok(?:ay)?|please|hey chirkut)[,.!]?\s+)*job\s*[,:;.\-–—]+\s*(?:(?:to|that|for)\b\s*)?(.+)$"#,
            // Hindi: "जॉब, …" or "एक जॉब करो: …".
            #"^(?:एक\s+)?जॉब(?:\s+करो)?\s*[,:;।\-–—]+\s*(.+)$"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text) else { continue }
            let rest = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
            // Too short to be work: "start a job" alone, or "job, please".
            return rest.split(whereSeparator: \.isWhitespace).count >= 3 ? rest : nil
        }
        return nil
    }

    /// The typed form of a spoken job request ("job: …" and, when one was said, "done when: …"); nil when it was not one.
    public static func typed(_ heard: String) -> String? {
        guard let body = body(heard) else { return nil }
        let (outcome, check) = split(body)
        guard !outcome.isEmpty else { return nil }
        return "job: " + outcome + (check.map { "\ndone when: " + $0 } ?? "")
    }

    /// The goal and the spoken check, if any: "… and it's done when Suite Desk shows Saved".
    static func split(_ body: String) -> (outcome: String, check: String?) {
        let pattern = #"[\s,;.]*\b(?:and\s+)?(?:(?:it|that)(?:'s|’s|\s+is)\s+|you(?:'re|’re|\s+are)\s+)?done\s+(?:when|once|if)\b[\s,:]*"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)),
              let range = Range(match.range, in: body) else { return (tidy(body), nil) }
        let check = tidy(String(body[range.upperBound...]), capital: false)
        return (tidy(String(body[..<range.lowerBound])), check.isEmpty ? nil : check)
    }

    /// Without the trailing full stop; the goal gets a capital first letter, a check keeps its own.
    static func tidy(_ text: String, capital: Bool = true) -> String {
        var out = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = out.last, ".!,;:।".contains(last) { out.removeLast() }
        out = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return capital ? out.prefix(1).uppercased() + out.dropFirst() : out
    }

    /// What was said while a job runs, as a change to it ("no, the second row"); nil for a word or two of reaction
    /// ("okay", "hmm") or a request for a new job, which is not a change to this one.
    public static func amendment(_ heard: String) -> String? {
        guard body(heard) == nil else { return nil }
        let text = tidy(heard)
        let words = text.split(whereSeparator: \.isWhitespace)
        guard words.count >= 2 else { return nil }
        let filler: Set<String> = ["ok", "okay", "hmm", "hmmm", "yes", "yeah", "haan", "accha", "achha", "nice", "cool", "good", "great", "thanks", "thank", "you", "wow", "fine", "alright", "right"]
        if words.allSatisfy({ filler.contains($0.lowercased().trimmingCharacters(in: .punctuationCharacters)) }) { return nil }
        return text
    }

    /// What Chirkut says when it takes a change.
    public static func amended(_ change: String) -> String { "Changing the job: \(change)." }

    /// The one sentence said before the job starts.
    public static func readBack(_ goal: GoalContract) -> String {
        let outcome = goal.headline.hasSuffix(".") ? String(goal.headline.dropLast()) : goal.headline
        guard let check = goal.verification.first else {
            return "Starting a job: \(outcome). There is no check, so you confirm it at the end."
        }
        return "Starting a job: \(outcome). Done when \(check)."
    }
}
