import Foundation
import Observation

/// One conversation: the messages, the draft, and the reply in progress.
@MainActor
@Observable
public final class ChatStore {
    public private(set) var messages: [ChatMessage] = []
    public var draft: String = ""
    public private(set) var isResponding = false
    /// The last failure, in words; cleared on the next send.
    public private(set) var errorText: String?
    /// True while push-to-talk is hearing the user; the draft fills as they speak.
    public var isListening = false

    public private(set) var provider: any ChatProvider
    private var replyTask: Task<Void, Never>?
    /// The complete answer to a question asked by voice. Not called for stopped or failed replies.
    @ObservationIgnored public var onVoiceAnswer: ((String) -> Void)?
    /// Called when a new question, Stop or New chat makes an answer being read aloud out of date.
    @ObservationIgnored public var onInterrupt: (() -> Void)?

    public init(provider: any ChatProvider) {
        self.provider = provider
    }

    public var status: ProviderStatus { provider.status() }

    /// Shows a problem that is not a reply failure (for example, the microphone is off).
    public func notice(_ text: String?) { errorText = text }

    public var canSend: Bool {
        !isResponding && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && status.isReady
    }

    /// Sends the draft and streams the reply into a new assistant message.
    public func send(byVoice: Bool = false) {
        let prompt = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canSend else { return }
        onInterrupt?()
        draft = ""
        errorText = nil
        messages.append(ChatMessage(role: .user, text: prompt))
        let reply = ChatMessage(role: .assistant, text: "")
        messages.append(reply)
        isResponding = true

        let stream = provider.reply(to: prompt)
        replyTask = Task { [weak self] in
            do {
                for try await text in stream {
                    self?.update(reply.id, text: text)
                }
                if byVoice, !Task.isCancelled, let self, let answer = self.messages.first(where: { $0.id == reply.id })?.text {
                    self.onVoiceAnswer?(answer)
                }
            } catch is CancellationError {
                // Stopped by the user; keep what arrived.
            } catch {
                self?.fail(reply.id, error)
            }
            self?.finish(reply.id)
        }
    }

    /// Stops the reply in progress, keeping what arrived so far.
    public func stop() {
        onInterrupt?()
        replyTask?.cancel()
        replyTask = nil
    }

    /// Starts over: clears the conversation and the provider's memory of it.
    public func newChat() {
        stop()
        messages = []
        errorText = nil
        isResponding = false
        provider.reset()
    }

    /// Switches provider; a new provider starts a new conversation.
    public func use(_ provider: any ChatProvider) {
        guard provider.id != self.provider.id else { return }
        newChat()
        self.provider = provider
    }

    private func update(_ id: UUID, text: String) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].text = text
    }

    private func fail(_ id: UUID, _ error: Error) {
        errorText = Self.describe(error)
        // Drop an empty reply bubble; keep a partial one.
        if let index = messages.firstIndex(where: { $0.id == id }), messages[index].text.isEmpty {
            messages.remove(at: index)
        }
    }

    private func finish(_ id: UUID) {
        isResponding = false
        replyTask = nil
        if let index = messages.firstIndex(where: { $0.id == id }), messages[index].text.isEmpty, errorText == nil {
            messages.remove(at: index)
        }
    }

    static func describe(_ error: Error) -> String {
        let text = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        return "Could not answer: \(text)"
    }
}
