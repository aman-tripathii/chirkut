import Assistant
import Foundation
import NotchShell

/// The assistant's action approvals as island cards, beside the coding agents' cards.
/// Allow runs the action; Deny, no answer within `timeout`, or a stopped run declines it.
@MainActor
final class AssistantApprovals {
    static let prefix = "assistant-"
    static let timeout: Duration = .seconds(120)

    private let queue = ApprovalQueue(prefix: AssistantApprovals.prefix, timeout: AssistantApprovals.timeout)

    /// Called whenever the cards change.
    var onChange: (() -> Void)? {
        get { queue.onChange }
        set { queue.onChange = newValue }
    }

    var prompts: [IslandPrompt] {
        queue.items.map { item in
            var prompt = IslandPrompt(
                id: item.id, title: "Chirkut assistant", headline: item.title, body: item.detail,
                actions: [.init(id: "deny", label: "Deny", role: .destructive),
                          .init(id: "allow", label: "Allow", role: .primary)]
            )
            prompt.tint = .question
            return prompt
        }
    }

    func ask(title: String, detail: String) async -> Bool { await queue.ask(title: title, detail: detail) }

    func resolve(_ id: String, allow: Bool) { queue.resolve(id, allow: allow) }

    /// The card shown last, for a spoken yes or no (slice 8.1): only that card, never an older one.
    var newest: ApprovalQueue.Item? { queue.items.last }
}
