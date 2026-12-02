import AgentBridge
import Foundation
import NotchShell

/// Maps waiting requests (permissions, questions, plans) onto island prompts, and prompt actions
/// back onto hook decisions.
enum ApprovalPresenter {
    enum PromptAction: String {
        case allow, alwaysAllow, deny, useTerminal
        case answer
        case approvePlan, keepPlanning
    }

    /// What a prompt action resolves to.
    enum Resolution: Equatable {
        /// Send this decision (nil = no decision, the agent's own dialog takes over).
        case decide(HookDecision?)
        /// Not actionable yet (an incomplete selection); keep the card.
        case ignore
    }

    static func prompt(for pending: ApprovalQueue.Pending) -> IslandPrompt {
        let title = pending.envelope.projectName ?? "Claude Code"
        let id = pending.id.uuidString
        let terminal = IslandPrompt.Action(id: PromptAction.useTerminal.rawValue, label: "Use terminal", role: .secondary)

        switch pending.kind {
        case .permission:
            let summary = ApprovalSummary(pending.envelope)
            var actions = [terminal, .init(id: PromptAction.deny.rawValue, label: "Deny", role: .destructive)]
            if pending.canAlwaysAllow {
                actions.append(.init(id: PromptAction.alwaysAllow.rawValue, label: "Always allow", role: .normal))
            }
            actions.append(.init(id: PromptAction.allow.rawValue, label: "Allow", role: .primary))
            return IslandPrompt(
                id: id, title: title, headline: summary.headline, body: summary.body,
                warning: summary.risk, actions: actions
            )

        case .question:
            guard let set = AgentQuestionSet(pending.envelope) else {
                // Malformed input: offer only the terminal, which renders it properly.
                return IslandPrompt(id: id, title: title, headline: "Asks a question", body: "", actions: [terminal])
            }
            let groups = set.questions.map { question in
                IslandPrompt.ChoiceGroup(
                    text: question.text,
                    options: question.options.map { .init(label: $0.label, detail: $0.detail) },
                    allowsMultiple: question.allowsMultiple
                )
            }
            var actions = [terminal]
            if !set.answersOnFirstClick {
                actions.append(.init(id: PromptAction.answer.rawValue, label: "Send", role: .primary,
                                     needsCompleteSelection: true))
            }
            return IslandPrompt(
                id: id, title: title,
                headline: set.questions.count == 1 ? "Asks a question" : "Asks \(set.questions.count) questions",
                choices: groups, actions: actions, layout: .choices,
                actionOnPick: set.answersOnFirstClick ? PromptAction.answer.rawValue : nil
            )

        case .plan:
            let review = PlanReview(pending.envelope)
            return IslandPrompt(
                id: id, title: title, headline: "Plan ready", body: review?.plan ?? "",
                actions: [
                    .init(id: PromptAction.useTerminal.rawValue, label: "Review in terminal", role: .secondary),
                    .init(id: PromptAction.keepPlanning.rawValue, label: "Keep planning", role: .normal),
                    .init(id: PromptAction.approvePlan.rawValue, label: "Approve plan", role: .primary),
                ],
                layout: .long
            )
        }
    }

    /// The resolution for an action on a pending request.
    static func resolution(
        for actionID: String, selections: [[Int]], pending: ApprovalQueue.Pending
    ) -> Resolution {
        guard let action = PromptAction(rawValue: actionID) else { return .ignore }
        let envelope = pending.envelope
        switch action {
        case .useTerminal:
            return .decide(nil)
        case .allow:
            return .decide(ApprovalChoice.allow.decision(for: envelope))
        case .alwaysAllow:
            return .decide(ApprovalChoice.alwaysAllow.decision(for: envelope))
        case .deny:
            return .decide(ApprovalChoice.deny.decision(for: envelope))
        case .answer:
            guard let decision = AgentQuestionSet(envelope)?.decision(for: envelope, selections: selections) else {
                return .ignore
            }
            return .decide(decision)
        case .approvePlan:
            return PlanReview(envelope).map { .decide($0.approve(envelope)) } ?? .ignore
        case .keepPlanning:
            return PlanReview(envelope).map { .decide($0.keepPlanning(envelope)) } ?? .ignore
        }
    }
}
