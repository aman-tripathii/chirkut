import AgentBridge
import Foundation
import NotchShell

/// Maps pending permission requests onto island prompts, and prompt clicks back onto choices.
enum ApprovalPresenter {
    static func prompt(for pending: ApprovalQueue.Pending) -> IslandPrompt {
        let summary = ApprovalSummary(pending.envelope)
        var actions: [IslandPrompt.Action] = [
            .init(id: ApprovalChoice.useTerminal.rawValue, label: "Use terminal", role: .secondary),
            .init(id: ApprovalChoice.deny.rawValue, label: "Deny", role: .destructive),
        ]
        if pending.canAlwaysAllow {
            actions.append(.init(id: ApprovalChoice.alwaysAllow.rawValue, label: "Always allow", role: .normal))
        }
        actions.append(.init(id: ApprovalChoice.allow.rawValue, label: "Allow", role: .primary))

        return IslandPrompt(
            id: pending.id.uuidString,
            title: pending.envelope.projectName ?? "Claude Code",
            headline: summary.headline,
            body: summary.body,
            warning: summary.risk,
            actions: actions
        )
    }

    /// The pending id and choice for a click, or nil if either is unknown.
    static func parse(promptID: String, actionID: String) -> (UUID, ApprovalChoice)? {
        guard let id = UUID(uuidString: promptID), let choice = ApprovalChoice(rawValue: actionID) else {
            return nil
        }
        return (id, choice)
    }
}
