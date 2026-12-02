import Assistant
import Foundation
import NotchShell

/// The assistant's action approvals as island cards, beside the coding agents' cards.
/// Allow runs the action; Deny, or no answer within `timeout`, declines it.
@MainActor
final class AssistantApprovals {
    static let prefix = "assistant-"
    static let timeout: Duration = .seconds(120)

    private struct Pending {
        let id: String
        let title: String
        let detail: String
        let continuation: CheckedContinuation<Bool, Never>
    }

    private var pending: [Pending] = []
    /// Called whenever the cards change.
    var onChange: (() -> Void)?

    var prompts: [IslandPrompt] {
        pending.map { item in
            var prompt = IslandPrompt(
                id: item.id, title: "Chirkut assistant", headline: item.title, body: item.detail,
                actions: [.init(id: "deny", label: "Deny", role: .destructive),
                          .init(id: "allow", label: "Allow", role: .primary)]
            )
            prompt.tint = .question
            return prompt
        }
    }

    func ask(title: String, detail: String) async -> Bool {
        let id = Self.prefix + UUID().uuidString
        return await withCheckedContinuation { continuation in
            pending.append(Pending(id: id, title: title, detail: detail, continuation: continuation))
            onChange?()
            Task { [weak self] in
                try? await Task.sleep(for: Self.timeout)
                self?.resolve(id, allow: false)
            }
        }
    }

    func resolve(_ id: String, allow: Bool) {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        let item = pending.remove(at: index)
        onChange?()
        item.continuation.resume(returning: allow)
    }
}
