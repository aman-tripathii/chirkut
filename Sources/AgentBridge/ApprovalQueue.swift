import Foundation

/// The user's answer on an approval card.
public enum ApprovalChoice: String, CaseIterable, Sendable {
    case allow
    case alwaysAllow
    case deny
    /// Hand the decision back to the agent's own dialog.
    case useTerminal

    /// The hook decision for this choice, or nil for "no decision" (use the terminal).
    public func decision(for envelope: HookEnvelope) -> HookDecision? {
        switch self {
        case .allow:
            return .allowPermission()
        case .alwaysAllow:
            guard let suggestions = envelope.permissionSuggestions,
                  case .array(let items) = suggestions, !items.isEmpty
            else { return .allowPermission() }
            return .allowPermission(updatedPermissions: suggestions)
        case .deny:
            return .denyPermission(message: "The user denied this in Chirkut.")
        case .useTerminal:
            return nil
        }
    }
}

/// Permission requests waiting for the user, each suspended until answered, timed out, or made
/// moot by the session moving on.
///
/// Fail-open by construction: every path that is not an explicit click resolves to nil
/// ("no decision"), which makes the agent show its own dialog.
@MainActor
public final class ApprovalQueue {
    public struct Pending: Identifiable, Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            case permission
            case question
            case plan
        }

        public let id: UUID
        public let envelope: HookEnvelope
        public let receivedAt: Date

        /// The card to show. Claude Code also asks *permission* to use AskUserQuestion and
        /// ExitPlanMode (seen live in VS Code), so those get the question and plan cards whichever
        /// event carried them.
        public var kind: Kind {
            switch envelope.toolName {
            case "AskUserQuestion": .question
            case "ExitPlanMode": .plan
            default: .permission
            }
        }

        /// "Always allow" is offered only when the agent suggested a rule to save.
        public var canAlwaysAllow: Bool {
            if case .array(let items)? = envelope.permissionSuggestions { return !items.isEmpty }
            return false
        }
    }

    /// The cards "Allow all" may approve together: plain permission requests with no risk flag
    /// and short enough to read on the card. Questions, plans, risky commands (RiskClassifier)
    /// and long bodies are always left for one-by-one review.
    public nonisolated static func safeToAllowTogether(_ pending: [Pending]) -> [Pending] {
        pending.filter { item in
            guard item.kind == .permission else { return false }
            let summary = ApprovalSummary(item.envelope)
            return summary.risk == nil && !summary.needsFullView
        }
    }

    /// Allows each of `ids` that is still waiting. Returns the ones it allowed.
    @discardableResult
    public func allowAll(_ ids: [UUID]) -> [UUID] {
        ids.filter { answer($0, with: .allow) != nil }
    }

    public private(set) var pending: [Pending] = []
    /// Called whenever `pending` changes.
    public var onChange: (() -> Void)?
    /// Called with the session id when cards close because the user answered elsewhere.
    public var onSettledElsewhere: ((String) -> Void)?
    /// How long a card waits; the island draws it as a countdown.
    public var waitLimit: Duration { timeout }

    private let timeout: Duration
    private var continuations: [UUID: CheckedContinuation<HookDecision?, Never>] = [:]

    /// - Parameter timeout: how long a card waits before the agent's own dialog takes over.
    public init(timeout: Duration = .seconds(120)) {
        self.timeout = timeout
    }

    /// Shows a card and waits for the answer. Returns nil on timeout, cancellation, "use terminal",
    /// or when the session moves on without us.
    public func request(_ envelope: HookEnvelope) async -> HookDecision? {
        let isQuestion = ["AskUserQuestion", "ExitPlanMode"].contains(envelope.toolName ?? "")
        // Sessions that never sent the follow-up leave entries behind; drop the stale ones.
        handedBack = handedBack.filter { Date().timeIntervalSince($0.value) < Self.handBackWindow }
        // The question card was just handed back to the editor (it waited its time, or the user
        // chose the terminal): Claude Code then asks permission to show the same question, and a
        // second card for it only doubled it (2026-12-11). The editor already shows it.
        if isQuestion, envelope.hookEventName == "PermissionRequest",
           let handed = handedBack[envelope.sessionID], Date().timeIntervalSince(handed) < Self.handBackWindow {
            handedBack[envelope.sessionID] = nil
            return nil
        }
        let decision = await show(envelope)
        if isQuestion, envelope.hookEventName == "PreToolUse", decision == nil { handedBack[envelope.sessionID] = .now }
        return decision
    }

    /// Questions handed back to the editor, by session, so the permission request that follows
    /// does not show them again.
    private var handedBack: [String: Date] = [:]
    static let handBackWindow: TimeInterval = 30

    private func show(_ envelope: HookEnvelope) async -> HookDecision? {
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: nil)
                    return
                }
                continuations[id] = continuation
                pending.append(Pending(id: id, envelope: envelope, receivedAt: .now))
                onChange?()
                Task { [weak self, timeout] in
                    try? await Task.sleep(for: timeout)
                    self?.finish(id, with: nil)
                }
            }
        } onCancel: {
            // The hook went away while the card waited: the agent ended it because the user
            // answered in the terminal or editor (or the agent gave up). Close it as answered there.
            Task { @MainActor [weak self] in
                guard let self, let sessionID = self.pending.first(where: { $0.id == id })?.envelope.sessionID else { return }
                self.finish(id, with: nil)
                self.onSettledElsewhere?(sessionID)
            }
        }
    }

    /// The user's click on a permission card. Returns the decision sent, or nil if the card was
    /// already gone.
    @discardableResult
    public func answer(_ id: UUID, with choice: ApprovalChoice) -> HookDecision? {
        guard let item = pending.first(where: { $0.id == id }) else { return nil }
        let decision = choice.decision(for: item.envelope)?.compatible(with: item.envelope.agent)
        finish(id, with: decision)
        return decision
    }

    /// Resolves a card with a decision built elsewhere (question answers, plan review). Nil means
    /// "no decision". Returns false if the card was already gone.
    @discardableResult
    public func resolve(_ id: UUID, with decision: HookDecision?) -> Bool {
        guard continuations[id] != nil else { return false }
        finish(id, with: decision)
        return true
    }

    /// Drops cards the session has moved past, so a request answered in the terminal does not
    /// leave a stale card. A finished turn or ended session clears all of that session's cards;
    /// `PostToolUse` clears only the card for that exact tool call.
    public func dismissResolved(by event: HookEnvelope) {
        let stale: [UUID]
        switch event.hookEventName {
        case "Stop", "SessionEnd", "UserPromptSubmit":
            stale = pending.filter { $0.envelope.sessionID == event.sessionID }.map(\.id)
        case "PermissionRequest", "PreToolUse":
            // A newer request from the session means the older ones were settled elsewhere (e.g.
            // "No" in the terminal, which sends no PostToolUse).
            stale = pending.filter { $0.envelope.sessionID == event.sessionID }.map(\.id)
        case "PostToolUse":
            // The same tool finished in that session: the card was answered in Claude Code. Match
            // by tool, not input: the input that comes back can differ (answers added, or
            // normalised), which left answered cards behind. Two same-tool calls in flight at once
            // could clear the wrong one; that only hands it back to Claude Code's own dialog.
            stale = pending.filter {
                $0.envelope.sessionID == event.sessionID && $0.envelope.toolName == event.toolName
            }.map(\.id)
        default:
            stale = []
        }
        for id in stale { finish(id, with: nil) }
        // A new request or prompt is not an answer elsewhere; a tool finishing or a turn ending is.
        if !stale.isEmpty, ["PostToolUse", "Stop"].contains(event.hookEventName) {
            onSettledElsewhere?(event.sessionID)
        }
    }

    /// Drops every card of `sessionID` (answered in the terminal, seen in Claude Code's registry).
    public func dismissAll(sessionID: String) {
        let stale = pending.filter({ $0.envelope.sessionID == sessionID }).map(\.id)
        for id in stale { finish(id, with: nil) }
        if !stale.isEmpty { onSettledElsewhere?(sessionID) }
    }

    private func finish(_ id: UUID, with decision: HookDecision?) {
        guard let continuation = continuations.removeValue(forKey: id) else { return }
        // The one place every decision passes: reshape it for the agent that asked.
        let agent = pending.first { $0.id == id }?.envelope.agent ?? .claude
        pending.removeAll { $0.id == id }
        onChange?()
        continuation.resume(returning: decision?.compatible(with: agent))
    }
}
