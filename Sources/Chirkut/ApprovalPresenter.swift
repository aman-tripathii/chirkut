import AgentBridge
import Foundation
import NotchShell

/// Maps waiting requests (permissions, questions, plans) onto island prompts, and prompt actions
/// back onto hook decisions.
enum ApprovalPresenter {
    enum PromptAction: String {
        case allow, alwaysAllow, deny, useTerminal
        case answer
        case approvePlan, approvePlanAcceptEdits, approvePlanAskEachTime, keepPlanning
    }

    /// What a prompt action resolves to.
    enum Resolution: Equatable {
        /// Send this decision (nil = no decision, the agent's own dialog takes over).
        case decide(HookDecision?)
        /// Not actionable yet (an incomplete selection); keep the card.
        case ignore
    }

    /// What "Allow all" would cover right now: the safe permission requests, each named by its
    /// project and the exact command or file.
    static func bulkAllow(for pending: [ApprovalQueue.Pending]) -> IslandBulkAllow {
        let safe = ApprovalQueue.safeToAllowTogether(pending)
        let entries = safe.map { item in
            let summary = ApprovalSummary(item.envelope)
            let project = item.envelope.projectName ?? item.envelope.agent.displayName
            return IslandBulkAllow.Entry(id: item.id.uuidString, title: "\(project) · \(summary.headline)",
                                         detail: summary.body.isEmpty ? (item.envelope.toolName ?? "") : summary.body)
        }
        return IslandBulkAllow(entries: entries, leftOut: pending.count - safe.count)
    }

    /// The card for a waiting request, tinted by kind with its countdown.
    static func prompt(for pending: ApprovalQueue.Pending, waitLimit: Duration) -> IslandPrompt {
        var prompt = basePrompt(for: pending)
        prompt.tint = pending.kind == .permission ? .approval : .question
        prompt.itemID = pending.envelope.sessionID
        prompt.expiresAt = pending.receivedAt.addingTimeInterval(Double(waitLimit.components.seconds))
        return prompt
    }

    private static func basePrompt(for pending: ApprovalQueue.Pending) -> IslandPrompt {
        let title = pending.envelope.projectName ?? pending.envelope.agent.displayName
        let id = pending.id.uuidString
        let terminal = IslandPrompt.Action(id: PromptAction.useTerminal.rawValue, label: "Use terminal", role: .secondary)

        switch pending.kind {
        case .permission:
            let summary = ApprovalSummary(pending.envelope)
            var actions = [terminal, .init(id: PromptAction.deny.rawValue, label: "Deny", role: .destructive)]
            if pending.canAlwaysAllow {
                actions.append(.init(id: PromptAction.alwaysAllow.rawValue, label: "Always allow", role: .normal,
                                     needsFullView: true))
            }
            actions.append(.init(id: PromptAction.allow.rawValue, label: "Allow", role: .primary, needsFullView: true))
            return IslandPrompt(
                id: id, title: title, headline: summary.headline, body: summary.body,
                warning: summary.risk, actions: actions, gatedUntilShown: summary.needsFullView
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
            var actions: [IslandPrompt.Action] = [
                .init(id: PromptAction.useTerminal.rawValue, label: "Review in terminal", role: .secondary),
                .init(id: PromptAction.keepPlanning.rawValue, label: "Keep planning", role: .normal),
            ]
            if pending.envelope.hookEventName == "PermissionRequest" {
                // Approve straight into a mode, as Claude Code's own plan dialog offers.
                actions.append(.init(id: PromptAction.approvePlanAskEachTime.rawValue, label: "Approve, ask each time", role: .normal))
                actions.append(.init(id: PromptAction.approvePlanAcceptEdits.rawValue, label: "Approve, accept edits", role: .primary))
            } else {
                actions.append(.init(id: PromptAction.approvePlan.rawValue, label: "Approve plan", role: .primary))
            }
            return IslandPrompt(
                id: id, title: title, headline: "Plan ready", body: review?.plan ?? "",
                actions: actions, layout: .long
            )
        }
    }

    /// The resolution for an action on a pending request.
    static func resolution(
        for actionID: String, selections: [[Int]], custom: [Int: String] = [:], pending: ApprovalQueue.Pending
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
            guard let decision = AgentQuestionSet(envelope)?.decision(for: envelope, selections: selections, custom: custom) else {
                return .ignore
            }
            return .decide(decision)
        case .approvePlan:
            return PlanReview(envelope).map { .decide($0.approve(envelope)) } ?? .ignore
        case .approvePlanAcceptEdits:
            return PlanReview(envelope).map { .decide($0.approve(envelope, mode: .acceptEdits)) } ?? .ignore
        case .approvePlanAskEachTime:
            return PlanReview(envelope).map { .decide($0.approve(envelope, mode: .askEachTime)) } ?? .ignore
        case .keepPlanning:
            return PlanReview(envelope).map { .decide($0.keepPlanning(envelope)) } ?? .ignore
        }
    }
}
