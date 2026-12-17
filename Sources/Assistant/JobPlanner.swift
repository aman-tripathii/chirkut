import Foundation

// Phase 7, slice 7.4: a plan before the first step. Giving an agent a correct plan improved accuracy by
// roughly 40% to 50% over plain ReAct in an enterprise sandbox (EMNLP 2025), and a 4B model plans worse
// than it executes, so the plan may come from a stronger model while the steps stay on this Mac.
// The planner sees the goal and, when re-planning, the one-line steps so far and the checks still false.
// It never sees the screen. Checks it proposes become the checklist only when the user wrote none, and
// never replace it later (frozen gate targets): the planner cannot move the finish line.

/// A plan: what to do, and how the verifier will know it is done.
public struct JobPlan: Codable, Equatable, Sendable {
    public var steps: [String]
    public var checks: [String]

    /// The plan as the executing model reads it.
    public var text: String {
        "Plan:\n" + steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
    }
}

/// Writes and rewrites job plans with one model call each.
@MainActor
public final class JobPlanner {
    /// Shown while it plans ("Claude in the cloud"), so a cloud call is never silent.
    public let name: String
    public let isCloud: Bool
    /// Sends one request without tools; returns the text.
    private let ask: (_ system: String, _ user: String) async throws -> String
    /// Characters sent and received so far, about four to a token: the cost side of the 7.4 comparison.
    public private(set) var characters = 0

    static let maxSteps = 10, maxChecks = 6

    public init(name: String, isCloud: Bool, ask: @escaping (_ system: String, _ user: String) async throws -> String) {
        self.name = name
        self.isCloud = isCloud
        self.ask = ask
    }

    /// Asks through an agent backend with no tools offered.
    public convenience init(name: String, isCloud: Bool, backend: AgentBackend) {
        self.init(name: name, isCloud: isCloud) { system, user in
            try await backend.turn(messages: [.user(user)], tools: [], system: system) { _ in }.text
        }
    }

    static let instructions = """
    You plan a job that another, smaller assistant will carry out on a Mac by reading app windows and clicking, typing \
    and choosing menu items. Write short, concrete steps it can follow one by one, each one action or one reading, \
    naming the app, the tab or window, and the exact text or value. Put a reading before any step that needs what it \
    reads. Then write checks: statements about the app windows at the end that are true only if the job is done. Write \
    each check as: <App> shows "<exact text>" or <App> does not show "<exact text>" whenever possible.
    Answer in exactly this form and nothing else:
    STEPS:
    1. ...
    CHECKS:
    - ...
    """

    /// The first plan. `checks` in the result are empty when the user already wrote some.
    public func plan(_ goal: GoalContract) async throws -> JobPlan {
        var user = "Job: \(goal.outcome)"
        if !goal.constraints.isEmpty { user += "\nRules: " + goal.constraints.joined(separator: "; ") }
        if !goal.boundaries.isEmpty { user += "\nNever: " + goal.boundaries.joined(separator: "; ") }
        if !goal.verification.isEmpty { user += "\nThe user's own checks (do not write others): " + goal.verification.joined(separator: "; ") }
        var plan = try await request(user)
        if !goal.verification.isEmpty { plan.checks = [] }
        return plan
    }

    /// A new plan after the screen check found checks still false.
    public func replan(_ goal: GoalContract, done: [String], stillFalse: [String]) async throws -> JobPlan {
        var user = "Job: \(goal.outcome)"
        if !goal.boundaries.isEmpty { user += "\nNever: " + goal.boundaries.joined(separator: "; ") }
        user += "\n\nSteps taken so far:\n" + (done.isEmpty ? "(none)" : done.suffix(20).enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))
        user += "\n\nThe screen check found these still false:\n" + stillFalse.map { "- " + $0 }.joined(separator: "\n")
        user += "\n\nWrite the steps that are still needed from here. Write no checks."
        var plan = try await request(user)
        plan.checks = []
        return plan
    }

    private func request(_ user: String) async throws -> JobPlan {
        let text = try await ask(Self.instructions, user)
        characters += Self.instructions.count + user.count + text.count
        let plan = Self.parse(text)
        guard !plan.steps.isEmpty else { throw ProviderError.badResponse }
        return plan
    }

    /// Reads the STEPS and CHECKS sections; numbering, bullets and blank lines are forgiven.
    static func parse(_ text: String) -> JobPlan {
        var plan = JobPlan(steps: [], checks: [])
        var section = ""
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let upper = line.uppercased().trimmingCharacters(in: CharacterSet(charactersIn: "*#: "))
            if upper == "STEPS" || upper == "CHECKS" { section = upper; continue }
            let item = line.replacingOccurrences(of: #"^(\d+[.)]|[-*•])\s*"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            guard !item.isEmpty, item != line || section == "CHECKS" && !line.isEmpty else { continue }
            if section == "STEPS", plan.steps.count < maxSteps { plan.steps.append(item) }
            if section == "CHECKS", plan.checks.count < maxChecks { plan.checks.append(item) }
        }
        return plan
    }
}
