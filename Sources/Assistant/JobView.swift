import Foundation

/// Phase 7, slice 7.2: what a job sends at each step. A 4B model loses track of a long chain when
/// every reading stays in its context, and the prompt grows with each step until it no longer fits.
/// Instead the view is rebuilt every step:
/// - the job's goal first, the same at every step, so the model server can reuse its cached prefix;
/// - the last `keep` steps in full (the newest snapshot, the result just returned);
/// - every step as one line in the recap, failures with the first line of what went wrong;
/// - a recap at the very end, where a small model reads best: the steps so far, the notes the model
///   wrote down, and the checks still unticked (Strands' todo re-surfacing, Manus' recitation).
/// Old readings leave the view, so the model is told to write what it needs later as "Note:" lines
/// in its own words, which are carried forward (OpenClaw's flush before compaction, without the extra turn).
enum JobView {
    static let keep = 2
    static let shownSteps = 8
    static let shownNotes = 8
    static let noteLength = 200

    static let instructions = "This is a job with several steps. Readings from more than two steps ago are removed from what you see. Before you act on something you read, write each fact you will need later on its own line starting with \"Note:\", for example \"Note: INV-31 is 1,250 rupees\". Your notes, the steps so far and what is still to check are listed after the latest result."

    static func build(_ messages: [AgentMessage], goal: String, checklist: [ChecklistItem], plan: [String] = [], describe: (ToolCall) -> String) -> [AgentMessage] {
        // The job starts at its goal; anything before it (earlier chat) is not part of the job.
        let start = messages.lastIndex { if case .user(let text) = $0 { text == goal } else { false } } ?? messages.startIndex
        let job = Array(messages[start...])
        let turns = job.indices.filter { if case .assistant(_, let calls, _) = job[$0] { !calls.isEmpty } else { false } }
        guard turns.count > keep else { return job.isEmpty ? messages : withRecap(job, lines: lines(job, upTo: job.endIndex, describe: describe), notes: notes(job), checklist: checklist, plan: plan) }
        let cut = turns[turns.count - keep]
        var view = [job[0]]
        // The user's latest word inside the job (a nudge) stays, before the steps it led to.
        if let nudge = job[1..<cut].last(where: { if case .user = $0 { true } else { false } }) {
            view.append(.assistant(text: "Working on it.", calls: [], rawAnthropic: nil))
            view.append(nudge)
        }
        view += job[cut...]
        return withRecap(view, lines: lines(job, upTo: job.endIndex, describe: describe), notes: notes(job), checklist: checklist, plan: plan)
    }

    /// One line per step before `end`: what it was and how it went.
    static func lines(_ job: [AgentMessage], upTo end: Int, describe: (ToolCall) -> String) -> [String] {
        var results: [String: ToolResult] = [:]
        for case .results(let list) in job { list.forEach { results[$0.callID] = $0 } }
        var lines: [String] = []
        for case .assistant(_, let calls, _) in job[..<end] {
            for call in calls {
                let outcome: String
                if let result = results[call.id] {
                    let first = result.content.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
                    outcome = result.isError || result.content.hasPrefix("The user declined") ? "failed: " + String(first.prefix(100)) : didNothing(result.content) ? "nothing changed" : "worked"
                } else {
                    outcome = "no result"
                }
                lines.append(describe(call) + ": " + outcome)
            }
        }
        return lines
    }

    /// A click whose own result says it did nothing. Listed as "worked", it read as a message opened or a tab reached.
    static func didNothing(_ content: String) -> Bool {
        [ClickTextTool.nothingChanged, UIClickTool.nothingChanged, UIClickTool.alreadyOpen].contains { content.contains($0) }
    }

    /// The model's own "Note:" lines, newest last, each kept short.
    static func notes(_ job: [AgentMessage]) -> [String] {
        var notes: [String] = []
        let goal = job.lazy.compactMap { if case .user(let text) = $0 { text } else { nil } }.first ?? ""
        for case .assistant(let text, _, _) in job {
            for line in text.split(whereSeparator: \.isNewline) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.lowercased().hasPrefix("note:") else { continue }
                let note = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                if !note.isEmpty, !notes.contains(note), isFact(note, goal: goal) { notes.append(String(note.prefix(noteLength))) }
            }
        }
        return Array(notes.suffix(shownNotes))
    }

    /// Whether a note is worth one of the eight places. Gemma writes the goal again ("The user wants me to…"), its plan
    /// ("The next step is…") and refs that stop working at the next snapshot, and those pushed the facts it had read out
    /// of the recap (bench, 2026-12-24). A note that opens that way stays only when it holds a number or an address
    /// the goal does not have; a note with a ref never stays. Every other note is kept.
    static func isFact(_ note: String, goal: String) -> Bool {
        if note.range(of: #"\bs[a-z0-9]{3}:e[0-9]+\b"#, options: .regularExpression) != nil { return false }
        let plan = #"^(?:the (?:user|goal|task|instructions?|approved steps?|next step|first step|current step|previous steps?|subsequent steps?|provided (?:plan|step|instructions?)|sequence of actions|required changes)\b|(?:i|we) (?:need|will|must|should|have to|am going to|tried|have (?:clicked|opened|listed|successfully))\b|i'll\b|once i\b|after (?:saving|calculation)\b|the (?:current|previous) (?:view|snapshot|state)\b)"#
        guard note.replacingOccurrences(of: "\u{2019}", with: "'").range(of: plan, options: [.regularExpression, .caseInsensitive]) != nil else { return true }
        let value = try? NSRegularExpression(pattern: #"[\w.+-]+@[\w-]+\.[\w.]+|\w*\d[\d,.]*\w*"#)
        let known = goal.lowercased()
        return value?.matches(in: note, range: NSRange(note.startIndex..., in: note)).contains { match in
            guard let range = Range(match.range, in: note) else { return false }
            return !known.contains(note[range].lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ",.")))
        } ?? false
    }

    static func goal(_ view: [AgentMessage]) -> String {
        if case .user(let text)? = view.first { text } else { "" }
    }

    /// The parts of a request that asks for several things: "find the amount, save it in the Amount tab, then save a
    /// mail draft" is three. Cut only before a word that starts a new thing to do, so the words stay the user's own; empty for a
    /// request with one part. Gemma saved the amount, lost sight of the mail and went back to the Inbox (iMac, 2026-12-31).
    static func parts(_ goal: String) -> [String] {
        let verbs = "add|answer|archive|attach|book|change|check|choose|click|close|copy|create|delete|draft|drag|fill|find|forward|mark|move|open|paste|pay|press|put|read|remove|rename|replace|reply|save|schedule|search|select|send|set|share|star|submit|switch|tell|tick|turn|type|untick|update|write"
        let separator = #"(?:\s*[,;.:]\s*(?:and\s+)?(?:then\s+)?|\s+and\s+(?:then\s+)?|\s+then\s+)(?=(?:"# + verbs + #")\b)"#
        guard goal.count <= 1200, !goal.contains("\n\n"), let regex = try? NSRegularExpression(pattern: separator, options: .caseInsensitive) else { return [] }
        var out: [String] = [], from = goal.startIndex
        for match in regex.matches(in: goal, range: NSRange(goal.startIndex..., in: goal)) {
            guard let range = Range(match.range, in: goal) else { continue }
            out.append(String(goal[from..<range.lowerBound])); from = range.upperBound
        }
        out.append(String(goal[from...]))
        // "In Suite Desk" and "if Auto Sync is on" are not things to do: each stays with what follows it.
        var joined: [String] = [], isOpen = false
        for piece in out.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !piece.isEmpty {
            if isOpen, let last = joined.popLast() { joined.append(last + ", " + piece) } else { joined.append(piece) }
            isOpen = piece.range(of: "^(?:" + verbs + ")\\b", options: [.regularExpression, .caseInsensitive]) == nil
                || piece.range(of: #"\b(?:if|when|unless)\b[^,;]*$"#, options: [.regularExpression, .caseInsensitive]) != nil
        }
        out = joined
        return (2...8).contains(out.count) ? out : []
    }

    static func recap(lines: [String], notes: [String], checklist: [ChecklistItem], plan: [String] = [], parts asked: [String] = []) -> String {
        var parts: [String] = []
        // A plan written again after a failed check: the opening still has the old one.
        if !plan.isEmpty { parts.append("Updated plan:\n" + plan.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")) }
        if !lines.isEmpty {
            let shown = lines.suffix(shownSteps)
            let first = lines.count - shown.count + 1
            var block = "Steps so far:"
            if first > 1 { block += "\n(\(first - 1) earlier steps)" }
            for (offset, line) in shown.enumerated() { block += "\n\(first + offset). \(line)" }
            parts.append(block)
        }
        if !notes.isEmpty { parts.append("Your notes:\n" + notes.map { "- " + $0 }.joined(separator: "\n")) }
        let open = checklist.filter { !$0.passes }.map(\.check)
        if !open.isEmpty { parts.append("Still to check:\n" + open.map { "- " + $0 }.joined(separator: "\n")) }
        if !asked.isEmpty, !lines.isEmpty {
            parts.append("What the user asked for, part by part:\n" + asked.map { "- " + $0 }.joined(separator: "\n")
                         + "\nDo the first part that the steps above do not show as done. Do not do a finished part again.")
        }
        return parts.isEmpty ? "" : "[Job progress, from Chirkut, not from the tool]\n" + parts.joined(separator: "\n\n")
    }

    /// The recap goes at the end of the newest result, the last thing the model reads; after a nudge, at the end of
    /// that. Without it there, a job that was sent on lost its notes and went back to read the same facts again.
    static func withRecap(_ view: [AgentMessage], lines: [String], notes: [String], checklist: [ChecklistItem], plan: [String] = []) -> [AgentMessage] {
        if view.count > 1, case .user(let nudge)? = view.last {
            // The nudge already says what is open, with the new plan if there is one.
            let known = recap(lines: lines, notes: notes, checklist: [], parts: checklist.isEmpty && plan.isEmpty ? parts(goal(view)) : [])
            return known.isEmpty ? view : view.dropLast() + [.user(nudge + "\n\n" + known)]
        }
        let text = recap(lines: lines, notes: notes, checklist: checklist, plan: plan, parts: checklist.isEmpty && plan.isEmpty ? parts(goal(view)) : [])
        guard !text.isEmpty, case .results(var results)? = view.last, let last = results.last else { return view }
        var updated = ToolResult(callID: last.callID, name: last.name, content: last.content + "\n\n" + text, isError: last.isError)
        updated.image = last.image
        results[results.count - 1] = updated
        var out = view
        out[out.count - 1] = .results(results)
        return out
    }
}
