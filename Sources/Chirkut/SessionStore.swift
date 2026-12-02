import AgentBridge
import Foundation
import NotchShell
import Observation

/// Holds the live agent sessions and publishes them to the island as generic items.
@MainActor
@Observable
final class SessionStore {
    private(set) var tracker = SessionTracker()
    /// Called with the island items whenever the sessions change.
    var onChange: (([IslandItem]) -> Void)?

    /// Where a session runs, for jumping to its window.
    func origin(of sessionID: String) -> HookOrigin? {
        tracker.sessions[sessionID]?.origin
    }

    func apply(_ event: HookEnvelope) {
        let before = tracker
        tracker.apply(event, at: .now)
        if tracker != before { publish() }
    }

    func markApprovalAnswered(sessionID: String) {
        let before = tracker
        tracker.markApprovalAnswered(sessionID: sessionID, at: .now)
        if tracker != before { publish() }
    }

    func prune() {
        let before = tracker
        tracker.prune(at: .now)
        if tracker != before { publish() }
    }

    private func publish() {
        onChange?(tracker.ordered.map(Self.item))
    }

    static func item(for session: AgentSession) -> IslandItem {
        let status: IslandItem.Status
        let detail: String
        switch session.state {
        case .idle:
            status = .idle
            detail = "Ready"
        case .working:
            status = .working
            detail = "Working"
        case .needsApproval(let summary):
            status = .needsYou
            detail = summary.map { "Needs approval: \($0)" } ?? "Needs approval"
        case .needsAnswer:
            status = .needsYou
            detail = "Waiting for your answer"
        case .needsInput(let message):
            status = .needsYou
            detail = message ?? "Needs your input"
        case .done:
            status = .done
            detail = "Done"
        }
        return IslandItem(
            id: session.id,
            title: session.projectName ?? "Claude Code",
            detail: detail,
            status: status,
            since: session.stateSince
        )
    }
}
