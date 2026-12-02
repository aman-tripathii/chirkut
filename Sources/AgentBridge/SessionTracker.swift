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

        public var needsUser: Bool {
            switch self {
            case .needsApproval, .needsAnswer, .needsInput: true
            case .idle, .working, .done: false
            }
        }

        /// Sort rank: what needs the user first, then work in progress.
        var rank: Int {
            switch self {
            case .needsApproval, .needsAnswer, .needsInput: 0
            case .working: 1
            case .idle: 2
            case .done: 3
            }
        }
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

    public init() {}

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

    /// Drops sessions whose agent process has exited (a terminal closed without a clean
    /// `SessionEnd`), finished sessions past `doneLifetime`, and silent ones past `silenceLifetime`.
    /// `isAlive` is injectable for tests; sessions with no known agent pid rely on the timers.
    public mutating func prune(
        at now: Date,
        isAlive: (pid_t) -> Bool = ProcessAncestry.isAlive
    ) {
        sessions = sessions.filter { _, session in
            if let pid = session.origin?.agentPID, !isAlive(pid) { return false }
            if now.timeIntervalSince(session.lastActivity) > Self.silenceLifetime { return false }
            if session.state == .done, now.timeIntervalSince(session.stateSince) > Self.doneLifetime {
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

    /// The state an event moves a session to, or nil to leave it unchanged.
    static func nextState(after event: HookEnvelope, from current: AgentSession.State) -> AgentSession.State? {
        switch event.hookEventName {
        case "UserPromptSubmit", "PostToolUse":
            return .working
        case "PermissionRequest":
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
        default:
            // SessionStart (new sessions start idle) and anything unknown: no state change.
            return nil
        }
    }
}
