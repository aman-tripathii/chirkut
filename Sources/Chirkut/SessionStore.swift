import AgentBridge
import Foundation
import NotchShell
import Observation

/// Holds the live agent sessions and publishes them to the island as generic items and gauges.
@MainActor
@Observable
final class SessionStore {
    private(set) var tracker = SessionTracker()
    /// Called with the island items whenever the sessions change.
    var onChange: (([IslandItem]) -> Void)?
    /// Called with the plan meters whenever they change.
    var onGaugesChange: (([IslandGauge]) -> Void)?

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

    func applyRegistry(_ entries: [String: ClaudeSessionRegistry.Entry]) {
        let before = tracker
        tracker.applyRegistry(entries)
        if tracker != before { publish() }
    }

    func prune() {
        let before = tracker
        tracker.prune(at: .now)
        if tracker != before { publish() }
    }

    private func publish() {
        onChange?(tracker.ordered.map(Self.item))
        onGaugesChange?(Self.gauges(fiveHour: tracker.fiveHour, sevenDay: tracker.sevenDay))
    }

    // MARK: - Mapping

    static func item(for session: AgentSession) -> IslandItem {
        let status: IslandItem.Status
        let state: String
        switch session.state {
        case .idle:
            status = .idle
            state = "Ready"
        case .working:
            status = .working
            state = "Working"
        case .needsApproval(let summary):
            status = .needsYou
            state = summary.map { "Needs approval: \($0)" } ?? "Needs approval"
        case .needsAnswer:
            status = .needsYou
            state = "Waiting for your answer"
        case .needsInput(let message):
            status = .needsYou
            state = message ?? "Needs your input"
        case .done:
            status = .done
            state = "Done"
        }
        // The label (title or last prompt) tells apart several sessions in one project. A pending
        // approval already names its command, so it does not need the prompt too.
        // Working shows the latest step, done shows the answer's first line; otherwise the label
        // (title or prompt) tells sessions in one project apart. A pending approval already names
        // its command.
        let detail: String
        if status.isApprovalLike(session.state) {
            detail = state
        } else if case .working = session.state, let step = session.lastStep {
            detail = "\(state) · \(step)"
        } else if case .done = session.state, let answer = session.lastAnswer {
            detail = "\(state) · \(answer)"
        } else if let label = session.label {
            detail = "\(state) · \u{201C}\(label)\u{201D}"
        } else {
            detail = state
        }
        // Replies go in only while no dialog is waiting: typed keys would answer the dialog.
        let target = TerminalController.target(for: session.origin)
        return IslandItem(
            id: session.id,
            title: session.projectName ?? session.agent.displayName,
            // Claude Code is the default; other agents are named so a Codex row is never mistaken.
            detail: session.agent == .claude ? detail : "\(session.agent.displayName) · \(detail)",
            status: status,
            since: session.stateSince,
            trailing: session.costUSD.map(formatCost),
            iconBundleID: AttentionPresenter.app(for: session.origin)?.bundleIdentifier,
            canReply: target.acceptsReplies && !session.state.needsUser,
            diff: session.lastDiff.map(islandDiff),
            steps: session.steps,
            answer: session.state == .done ? session.lastAnswer : nil
        )
    }

    /// The agent's edit as the island's diff, capped so a huge Write stays light to draw.
    static func islandDiff(_ diff: LineDiff) -> IslandDiff {
        IslandDiff(path: diff.path, lines: diff.lines.prefix(400).map { line in
            let kind: IslandDiff.Kind = switch line.kind {
            case .added: .added
            case .removed: .removed
            case .context: .context
            }
            return (kind, line.text)
        })
    }

    static func formatCost(_ usd: Double) -> String {
        if usd > 0, usd < 0.01 { return "<$0.01" }
        return String(format: "$%.2f", usd)
    }

    static func gauges(fiveHour: RateWindow?, sevenDay: RateWindow?, now: Date = .now) -> [IslandGauge] {
        var gauges: [IslandGauge] = []
        if let fiveHour {
            gauges.append(IslandGauge(
                id: "five-hour", label: "5h", fraction: fiveHour.usedPercent / 100,
                caption: "\(Int(fiveHour.usedPercent.rounded()))% · resets \(time.string(from: fiveHour.resetsAt))"
            ))
        }
        if let sevenDay {
            gauges.append(IslandGauge(
                id: "seven-day", label: "7d", fraction: sevenDay.usedPercent / 100,
                caption: "\(Int(sevenDay.usedPercent.rounded()))% · resets \(day.string(from: sevenDay.resetsAt))"
            ))
        }
        return gauges
    }

    private static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter
    }()

    private static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("EEE")
        return formatter
    }()
}

private extension IslandItem.Status {
    func isApprovalLike(_ state: AgentSession.State) -> Bool {
        if case .needsApproval = state { return true }
        return false
    }
}
