import Foundation

// Phase 7, slice 7.7, part 1: skills. A job the screen check confirmed done leaves behind the steps that worked; they
// wait for the user's approval, and only an approved skill is ever shown to the model, for a later job like it.
// - Drafted from the job's own log (each action's plain-words summary and whether it worked), never by a model, so
//   a skill says exactly what was done. Hermes stages agent-written skills for approval the same way.
// - Text read from the screen or a page can appear in a step (a tab's name, a typed total). That is why nothing is
//   used before the user has read it and pressed Approve: tool-derived text never becomes an instruction by itself.
// - The goal of the slice: a repeated job takes fewer steps than its first run (the 7.7 exit check).

public struct Skill: Codable, Equatable, Sendable, Identifiable {
    public enum Status: String, Codable, Sendable { case staged, approved }

    public let id: UUID
    /// The job it came from, in its own words.
    public var goal: String
    public var steps: [String]
    public var status: Status
    public var created: Date
    /// The job log it was drafted from.
    public var source: UUID?
    /// Jobs it was shown to, and how many of them the screen check confirmed done.
    public var uses: Int
    public var successes: Int

    public init(id: UUID = UUID(), goal: String, steps: [String], status: Status = .staged, created: Date = Date(), source: UUID? = nil) {
        self.id = id; self.goal = goal; self.steps = steps; self.status = status; self.created = created; self.source = source
        uses = 0; successes = 0
    }

    /// The first line of the goal, for a list.
    public var name: String {
        let line = goal.split(whereSeparator: \.isNewline).first.map(String.init) ?? goal
        return line.count > 80 ? String(line.prefix(79)) + "…" : line
    }
}

public enum SkillDraft {
    /// Most steps a skill keeps: a longer one was mostly retries.
    public static let maxSteps = 12

    /// The actions that worked, in order, repeats in a row folded into one. Nil when nothing worked.
    public static func steps(from events: [JobEvent]) -> [String]? {
        var asked: [String: String] = [:]
        var steps: [String] = []
        for event in events {
            switch event {
            case .approvalAsked(let callID, _, let detail):
                asked[callID] = detail
            case .actionFinished(let callID, true):
                guard let detail = asked[callID], steps.last != detail else { continue }
                steps.append(detail)
            default:
                continue
            }
        }
        return steps.isEmpty || steps.count > maxSteps ? nil : steps
    }
}

/// Skills on disk: one JSON file, readable only by this user.
@MainActor
public final class SkillBook {
    public let url: URL
    public private(set) var skills: [Skill] = []
    public var onChange: (() -> Void)?

    /// How alike two goals must be for a skill to be offered: most of their words shared. A skill for a different
    /// job on the same screen ("the larger invoice" for "the total") would lead the model wrong.
    public static let threshold = 0.7

    public init(url: URL) {
        self.url = url
        let decoder = JSONDecoder()
        skills = (try? decoder.decode([Skill].self, from: Data(contentsOf: url))) ?? []
    }

    public static var standardURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Chirkut/Skills.json")
    }

    /// The approved skill for a goal like this one, the most alike first. Staged skills are never offered.
    public func match(_ goal: String) -> Skill? {
        skills.filter { $0.status == .approved }
            .map { ($0, Self.likeness($0.goal, goal)) }
            .filter { $0.1 >= Self.threshold }
            .max { $0.1 < $1.1 }?.0
    }

    /// Keeps a confirmed job's steps for approval. Not when an approved skill already covers the goal, and a staged
    /// one for the same goal is replaced only by a shorter way of doing it.
    @discardableResult
    public func stage(goal: String, steps: [String], source: UUID?, now: Date = Date()) -> Skill? {
        if match(goal) != nil { return nil }
        if let index = skills.firstIndex(where: { $0.status == .staged && Self.likeness($0.goal, goal) >= Self.threshold }) {
            guard steps.count < skills[index].steps.count else { return nil }
            skills[index].steps = steps
            skills[index].source = source
            skills[index].created = now
            save()
            return skills[index]
        }
        let skill = Skill(goal: goal, steps: steps, created: now, source: source)
        skills.append(skill)
        save()
        return skill
    }

    public func approve(_ id: UUID) { edit(id) { $0.status = .approved } }

    public func remove(_ id: UUID) {
        skills.removeAll { $0.id == id }
        save()
    }

    /// A job was given this skill; `done` when the screen check confirmed it.
    public func used(_ id: UUID, done: Bool) { edit(id) { $0.uses += 1; if done { $0.successes += 1 } } }

    /// A use counted as a success after all, when something other than the screen check confirmed it (the bench's checker).
    public func confirmed(_ id: UUID) { edit(id) { $0.successes = min($0.uses, $0.successes + 1) } }

    private func edit(_ id: UUID, _ change: (inout Skill) -> Void) {
        guard let index = skills.firstIndex(where: { $0.id == id }) else { return }
        change(&skills[index])
        save()
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(skills).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            NSLog("Chirkut: could not save skills: \(error)")
        }
        onChange?()
    }

    /// What the model is told with a job the skill fits.
    public static func hint(_ skill: Skill) -> String { hint(skill, done: []) }

    /// The skill's steps with those already done ticked and the next one marked, rebuilt every step from the job's
    /// log. Given as a plain list, the steps made the local model start over after each snapshot: checkboxes clicked 9
    /// times, flipping back and forth, and one draft typed 22 times (exit check, 2026-12-21).
    public static func hint(_ skill: Skill, done actions: [String]) -> String {
        let count = doneCount(skill.steps, actions: actions)
        let lines = skill.steps.enumerated().map { index, step in
            index < count ? "\(index + 1). \(step) (done)" : index == count ? "\(index + 1). \(step) (next)" : "\(index + 1). \(step)"
        }
        let advice = count >= skill.steps.count
            ? "All these steps are done: check the screen once, then finish."
            : "Do each step once, in order, from the next one. Never redo a done step: clicking a checkbox or switch again turns it back. Refs change between snapshots: take a fresh one before a click, and skip a step the screen shows is already as wanted."
        return "The user approved these steps for a job like this one; they worked before:\n" + lines.joined(separator: "\n") + "\n" + advice
    }

    /// How many of the skill's steps are done: its steps matched in order against the actions that worked.
    static func doneCount(_ steps: [String], actions: [String]) -> Int {
        var next = 0
        for action in actions where next < steps.count && action == steps[next] { next += 1 }
        return next
    }

    /// Every action that worked in the job so far, as its approval card worded it (the wording skills keep).
    public static func actions(from events: [JobEvent]) -> [String] {
        var asked: [String: String] = [:], out: [String] = []
        for event in events {
            switch event {
            case .approvalAsked(let callID, _, let detail): asked[callID] = detail
            case .actionFinished(let callID, true): if let detail = asked[callID] { out.append(detail) }
            default: continue
            }
        }
        return out
    }

    nonisolated static let common: Set<String> = ["a", "an", "the", "in", "on", "of", "to", "and", "or", "for", "with", "from", "at", "by", "it", "its",
                                      "is", "be", "that", "this", "s", "my", "me", "please", "then", "into", "as"]

    /// Shared words over all words of the two goals' first lines (Jaccard), small words left out.
    static func likeness(_ a: String, _ b: String) -> Double {
        func words(_ text: String) -> Set<String> {
            let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
            let lower = line.lowercased().replacingOccurrences(of: #"^\s*(job:|/job)\s*"#, with: "", options: .regularExpression)
            return Set(lower.split { !$0.isLetter && !$0.isNumber }.map(String.init)).subtracting(common)
        }
        let x = words(a), y = words(b)
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        return Double(x.intersection(y).count) / Double(x.union(y).count)
    }
}
