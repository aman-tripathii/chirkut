import Foundation

/// One coding-agent session as Chirkut sees it, built from hook events.
public struct AgentSession: Equatable, Sendable, Identifiable {
    public enum State: Equatable, Sendable {
        /// Started, no prompt yet.
        case idle
        /// Working on a prompt.
        case working
        /// Waiting for a permission decision; the summary is the command, path or tool.
        case needsApproval(String?)
        /// Waiting for an answer to AskUserQuestion or a plan approval.
        case needsAnswer
        /// Waiting for other input (an MCP elicitation, an agent asking for input).
        case needsInput(String?)
        /// Finished its turn.
        case done
        /// An error ended its turn; the reason in plain words.
        case failed(String)

        public var needsUser: Bool {
            switch self {
            case .needsApproval, .needsAnswer, .needsInput: true
            case .idle, .working, .done, .failed: false
            }
        }

        var isOver: Bool {
            switch self {
            case .done, .failed: true
            default: false
            }
        }

        /// Sort rank: what needs the user first, then failures, then work in progress.
        var rank: Int {
            switch self {
            case .needsApproval, .needsAnswer, .needsInput: 0
            case .failed: 1
            case .working: 2
            case .idle: 3
            case .done: 4
            }
        }
    }

    /// A helper Claude started inside the session.
    public struct Subagent: Equatable, Sendable, Identifiable {
        public let id: String
        public let type: String
        public var lastStep: String?
        public var lastActivity: Date
    }

    public let id: String
    public var cwd: String?
    public var state: State
    /// When `state` last changed. Drives the timer shown on the card.
    public var stateSince: Date
    /// When any event for this session last arrived.
    public var lastActivity: Date
    public let firstSeen: Date
    /// Where the session runs (the latest hook call's parent chain), if known.
    public var origin: HookOrigin?
    /// Which agent runs it.
    public var agent: AgentKind = .claude
    /// The session's title (SessionStart `session_title` or status-line `session_name`).
    public var title: String?
    /// The latest prompt's first line, shortened. Shown on screen only; never logged or stored.
    public var lastPrompt: String?
    /// What the agent last did ("Edited Auth.swift +12 −3"), from PostToolUse. Cleared on a new
    /// prompt.
    public var lastStep: String?
    /// The first line of the agent's final message for the turn, from Stop.
    public var lastAnswer: String?
    /// The latest file edit, for the diff card.
    public var lastDiff: LineDiff?
    /// What it did this turn, oldest first, at most `SessionTracker.maxSteps`.
    public var steps: [String] = []
    /// Running helpers, oldest first.
    public var subagents: [Subagent] = []
    /// From the status line: Claude Code's cost figure at list price, context fill, model.
    public var costUSD: Double?
    public var contextPercent: Double?
    /// From the transcript, for sessions without a status line (`TranscriptContext`).
    public var contextTokens: Int?
    public var modelName: String?

    /// What tells this session apart from others in the same project: its title, else the
    /// latest prompt.
    public var label: String? { title ?? lastPrompt }

    public var projectName: String? {
        cwd.map { URL(fileURLWithPath: $0).lastPathComponent }
    }
}

/// Turns the stream of hook events into the current set of sessions.
///
/// Pure value logic: no clocks, no I/O. The caller passes the time in, so every rule is testable.
public struct SessionTracker: Equatable, Sendable {
    /// A finished session stays visible this long.
    public static let doneLifetime: TimeInterval = 15 * 60
    /// A session with no events for this long is assumed gone (its terminal was closed without a
    /// clean `SessionEnd`). Long because a working session can run for an hour without a hook firing.
    public static let silenceLifetime: TimeInterval = 6 * 60 * 60

    public private(set) var sessions: [String: AgentSession] = [:]
    /// The account's plan windows, from the most recent status line that carried them.
    public private(set) var fiveHour: RateWindow?
    public private(set) var sevenDay: RateWindow?
    /// When Claude Code last reported the windows (they only arrive with its status line).
    public private(set) var ratesUpdatedAt: Date?

    /// A reading taken straight from Claude (`ClaudeUsage`) at `now`. It is the account's state at
    /// that moment, so an absent window (no five-hour window running) clears the old one.
    public mutating func applyUsage(_ reading: ClaudeUsage.Reading, at now: Date) {
        if let updated = ratesUpdatedAt, updated > now { return }
        fiveHour = reading.fiveHour
        sevenDay = reading.sevenDay
        ratesUpdatedAt = now
    }

    /// Puts back windows saved from an earlier run; ones that have already reset are dropped.
    public mutating func restoreRates(fiveHour: RateWindow?, sevenDay: RateWindow?, updatedAt: Date?, now: Date) {
        self.fiveHour = fiveHour.flatMap { $0.resetsAt > now ? $0 : nil }
        self.sevenDay = sevenDay.flatMap { $0.resetsAt > now ? $0 : nil }
        ratesUpdatedAt = (self.fiveHour ?? self.sevenDay) == nil ? nil : updatedAt
    }

    /// A helper silent for this long is dropped: one stopped with Escape sends no SubagentStop.
    static let subagentSilence: TimeInterval = 10 * 60

    static let promptLength = 60
    public static let maxSteps = 8

    public init() {}

    /// A prompt's first non-empty line, at most `promptLength` characters.
    static func shorten(_ prompt: String) -> String? {
        guard let line = prompt.split(whereSeparator: \.isNewline)
            .map({ $0.trimmingCharacters(in: .whitespaces) })
            .first(where: { !$0.isEmpty })
        else { return nil }
        return line.count > promptLength ? String(line.prefix(promptLength - 1)) + "…" : line
    }

    /// Applies one event received at `now`.
    public mutating func apply(_ event: HookEnvelope, at now: Date) {
        if event.hookEventName == "SessionEnd" {
            sessions[event.sessionID] = nil
            return
        }

        var session = sessions[event.sessionID] ?? AgentSession(
            id: event.sessionID, cwd: event.cwd, state: .idle,
            stateSince: now, lastActivity: now, firstSeen: now
        )
        if let cwd = event.cwd { session.cwd = cwd }
        if let origin = event.origin { session.origin = origin }
        session.agent = event.agent
        if let title = event.sessionTitle, !title.isEmpty { session.title = title }
        if event.hookEventName == "UserPromptSubmit" {
            if let prompt = event.prompt { session.lastPrompt = Self.shorten(prompt) ?? session.lastPrompt }
            session.lastStep = nil
            session.lastAnswer = nil
            session.steps = []
        }
        if event.hookEventName == "PostToolUse" {
            let step = StepDescriber.describe(toolName: event.toolName, input: event.toolInput)
            if let helper = session.subagents.firstIndex(where: { $0.id == event.subagentID }) {
                // A helper's step belongs to the helper, not to the session's own list.
                session.subagents[helper].lastActivity = now
                if let step { session.subagents[helper].lastStep = step }
            } else if let step {
                session.lastStep = step
                session.steps.append(step)
                if session.steps.count > Self.maxSteps { session.steps.removeFirst(session.steps.count - Self.maxSteps) }
            }
            if let diff = LineDiff.from(toolName: event.toolName, input: event.toolInput) {
                session.lastDiff = diff
            }
        }
        if let id = event.subagentID {
            if event.hookEventName == "SubagentStart", !session.subagents.contains(where: { $0.id == id }) {
                session.subagents.append(.init(id: id, type: event.subagentType ?? "", lastStep: nil, lastActivity: now))
            } else if event.hookEventName == "SubagentStop" {
                session.subagents.removeAll { $0.id == id }
            }
        }
        session.subagents.removeAll { now.timeIntervalSince($0.lastActivity) > Self.subagentSilence }
        if event.hookEventName == "Stop", let message = event.lastAssistantMessage {
            session.lastAnswer = Self.shorten(message)
        }
        if event.hookEventName == "StatusLine", let status = event.status {
            let snapshot = StatusSnapshot(status)
            if let cost = snapshot.costUSD { session.costUSD = cost }
            if let context = snapshot.contextPercent { session.contextPercent = context }
            if let model = snapshot.modelName { session.modelName = model }
            if let name = snapshot.sessionName, !name.isEmpty { session.title = name }
            if session.cwd == nil { session.cwd = snapshot.currentDir }
            if let window = snapshot.fiveHour { fiveHour = window }
            if let window = snapshot.sevenDay { sevenDay = window }
            if snapshot.fiveHour != nil || snapshot.sevenDay != nil { ratesUpdatedAt = now }
        }
        session.lastActivity = now

        if let next = Self.nextState(after: event, from: session.state), next != session.state {
            session.state = next
            session.stateSince = now
        }
        sessions[event.sessionID] = session
    }

    /// The user answered this session's approval, question or plan in Chirkut, so it is working
    /// again. A deny sends no `PostToolUse`, so without this the session would keep showing that it
    /// needs the user until it stops.
    public mutating func markApprovalAnswered(sessionID: String, at now: Date) {
        guard var session = sessions[sessionID] else { return }
        switch session.state {
        case .needsApproval, .needsAnswer: break
        default: return
        }
        session.state = .working
        session.stateSince = now
        session.lastActivity = now
        sessions[sessionID] = session
    }

    public mutating func applyContext(tokens: Int?, sessionID: String) {
        sessions[sessionID]?.contextTokens = tokens
    }

    /// Applies Claude Code's session registry: its `name` (from /rename or generated) becomes the
    /// session's title. Unknown sessions are not created from the registry alone.
    public mutating func applyRegistry(_ entries: [String: ClaudeSessionRegistry.Entry]) {
        for (id, entry) in entries {
            guard var session = sessions[id], let name = entry.name, session.title != name else { continue }
            session.title = name
            sessions[id] = session
        }
    }

    /// Drops sessions whose agent process has exited (a terminal closed without a clean
    /// `SessionEnd`), finished sessions past `doneLifetime`, and silent ones past `silenceLifetime`.
    /// `isAlive` is injectable for tests; sessions with no known agent pid rely on the timers.
    public mutating func prune(
        at now: Date,
        isAlive: (pid_t) -> Bool = ProcessAncestry.isAlive
    ) {
        if let window = fiveHour, window.resetsAt <= now { fiveHour = nil }
        if let window = sevenDay, window.resetsAt <= now { sevenDay = nil }
        for id in sessions.keys {
            sessions[id]?.subagents.removeAll { now.timeIntervalSince($0.lastActivity) > Self.subagentSilence }
        }
        sessions = sessions.filter { _, session in
            if let pid = session.origin?.agentPID, !isAlive(pid) { return false }
            if now.timeIntervalSince(session.lastActivity) > Self.silenceLifetime { return false }
            if session.state.isOver, now.timeIntervalSince(session.stateSince) > Self.doneLifetime {
                return false
            }
            return true
        }
    }

    /// Sessions that need the user first, then working, idle, done; most recent first within each.
    public var ordered: [AgentSession] {
        sessions.values.sorted { lhs, rhs in
            if lhs.state.rank != rhs.state.rank { return lhs.state.rank < rhs.state.rank }
            if lhs.lastActivity != rhs.lastActivity { return lhs.lastActivity > rhs.lastActivity }
            return lhs.id < rhs.id
        }
    }

    /// Claude Code's `StopFailure` error types (code.claude.com/docs/en/hooks) in plain words.
    static func failureReason(_ error: String?) -> String {
        switch error {
        case "rate_limit": "Rate or usage limit reached"
        case "authentication_failed", "oauth_org_not_allowed": "Sign in to Claude again"
        case "billing_error", "account_on_hold": "Billing problem on the account"
        case "model_not_found": "The model is not available"
        case "max_output_tokens": "The answer was too long"
        case "invalid_request": "Claude rejected the request"
        case "cloud_credential_error": "Cloud credentials failed"
        case "server_error": "Claude's servers had a problem"
        default: "Stopped by an error"
        }
    }

    /// The state an event moves a session to, or nil to leave it unchanged.
    static func nextState(after event: HookEnvelope, from current: AgentSession.State) -> AgentSession.State? {
        switch event.hookEventName {
        case "UserPromptSubmit", "PostToolUse":
            return .working
        case "PermissionRequest":
            // Claude Code also asks permission to use AskUserQuestion / ExitPlanMode: that is a
            // question or a plan waiting, not an approval.
            if ["AskUserQuestion", "ExitPlanMode"].contains(event.toolName ?? "") { return .needsAnswer }
            return .needsApproval(event.summary)
        case "PreToolUse":
            switch event.toolName {
            case "AskUserQuestion", "ExitPlanMode": return .needsAnswer
            default: return nil
            }
        case "Notification":
            switch event.notificationType {
            case "permission_prompt":
                // PermissionRequest usually arrived first with the exact command; keep that.
                if case .needsApproval = current { return nil }
                return .needsApproval(nil)
            case "agent_needs_input", "elicitation_dialog":
                return .needsInput(event.message)
            default:
                // idle_prompt arrives after Stop ("waiting for your next prompt"): already done.
                return nil
            }
        case "Stop":
            return .done
        case "StopFailure":
            return .failed(failureReason(event.error?.stringValue))
        default:
            // SessionStart (new sessions start idle) and anything unknown: no state change.
            return nil
        }
    }
}
