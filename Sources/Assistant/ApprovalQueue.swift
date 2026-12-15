import Foundation

/// Questions waiting for the user's Allow or Deny, oldest first. Deny, no answer within the
/// timeout, or the asking task being cancelled all decline. Cancelling matters: before this, a
/// run stopped by voice or Stop left its card up and its loop waiting until the timeout.
@MainActor
public final class ApprovalQueue {
    public struct Item: Equatable, Sendable {
        public let id: String
        public let title: String
        public let detail: String
    }

    private struct Waiting {
        let item: Item
        let continuation: CheckedContinuation<Bool, Never>
    }

    private var waiting: [Waiting] = []
    private let prefix: String
    private let timeout: Duration
    /// Called whenever the items change.
    public var onChange: (() -> Void)?

    public init(prefix: String, timeout: Duration) {
        self.prefix = prefix
        self.timeout = timeout
    }

    public var items: [Item] { waiting.map(\.item) }

    public func ask(title: String, detail: String) async -> Bool {
        let id = prefix + UUID().uuidString
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                // Cancelled before the card went up: decline without showing it.
                guard !Task.isCancelled else { return continuation.resume(returning: false) }
                waiting.append(Waiting(item: Item(id: id, title: title, detail: detail), continuation: continuation))
                onChange?()
                Task { [weak self, timeout] in
                    try? await Task.sleep(for: timeout)
                    self?.resolve(id, allow: false)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.resolve(id, allow: false) }
        }
    }

    public func resolve(_ id: String, allow: Bool) {
        guard let index = waiting.firstIndex(where: { $0.item.id == id }) else { return }
        let entry = waiting.remove(at: index)
        onChange?()
        entry.continuation.resume(returning: allow)
    }
}
