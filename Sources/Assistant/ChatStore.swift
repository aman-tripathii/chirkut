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
    /// Text selected in another app, sent with the next question, typed or spoken (⌃⌥/).
    public var selection: Selection?
    /// Files from the shelf, sent with the next question.
    public var files: [ShelfFile] = []
    /// What is on the shelf now: a question that names the shelf takes it along, also when spoken.
    @ObservationIgnored public var shelf: () -> [ShelfFile] = { [] }

    public private(set) var provider: any ChatProvider
    private var replyTask: Task<Void, Never>?
    /// The reply being written.
    @ObservationIgnored private var replyID: UUID?
    /// The complete answer to a question asked by voice. Not called for stopped or failed replies.
    @ObservationIgnored public var onVoiceAnswer: ((String) -> Void)?
    /// The reply to a spoken question as it is written, and its end (with the problem, if it failed).
    @ObservationIgnored public var onVoiceProgress: ((String) -> Void)?
    @ObservationIgnored public var onVoiceEnd: ((String?) -> Void)?
    /// Every question, typed or spoken.
    @ObservationIgnored public var onAsked: ((String) -> Void)?
    /// Called when a new question, Stop or New chat makes an answer being read aloud out of date.
    @ObservationIgnored public var onInterrupt: (() -> Void)?

    /// Past chats, newest first; empty while history is off.
    public private(set) var history: [SavedChat] = []
    /// The saved chat being shown or written.
    public private(set) var chatID = UUID()
    @ObservationIgnored private let archive: ChatArchive?
    public var keepsHistory: Bool { didSet { history = keepsHistory ? archive?.all() ?? [] : [] } }

    public init(provider: any ChatProvider, archive: ChatArchive? = nil, keepsHistory: Bool = true) {
        self.provider = provider
        self.archive = archive
        self.keepsHistory = keepsHistory
        if keepsHistory { history = archive?.all() ?? [] }
    }

    /// Shows a past chat; the next question continues it with the current provider.
    public func open(_ id: UUID) {
        guard let chat = history.first(where: { $0.id == id }), id != chatID || messages.isEmpty else { return }
        newChat()
        chatID = chat.id
        messages = chat.messages
        provider.restore(messages.answered)
    }

    public func deleteChat(_ id: UUID) {
        archive?.delete(id)
        history.removeAll { $0.id == id }
        if id == chatID { newChat() }
    }

    public func deleteHistory() {
        for chat in archive?.all() ?? [] { archive?.delete(chat.id) }
        history = []
        newChat()
    }

    private func saveChat() {
        guard keepsHistory, let archive, !messages.answered.isEmpty else { return }
        let chat = SavedChat(id: chatID, updated: .now, messages: messages)
        archive.save(chat)
        history.removeAll { $0.id == chatID }
        history.insert(chat, at: 0)
        for old in history.dropFirst(ChatArchive.limit) { archive.delete(old.id) }
        history = Array(history.prefix(ChatArchive.limit))
    }

    public var status: ProviderStatus { provider.status() }

    /// Shows a problem that is not a reply failure (for example, the microphone is off).
    public func notice(_ text: String?) { errorText = text }

    public var canSend: Bool {
        !isResponding && (selection != nil || !files.isEmpty || !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) && status.isReady
    }

    /// Sends the draft and streams the reply into a new assistant message.
    public func send(byVoice: Bool = false) {
        let typed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canSend else { return }
        if files.isEmpty, ToolPicker.matches(word: "shelf", in: typed.lowercased()) || typed.contains("शेल्फ") { files = shelf() }
        let question = ChatMessage(role: .user, text: !typed.isEmpty ? typed : selection == nil ? Shelf.defaultQuestion : Selection.defaultQuestion, selection: selection,
                                   files: files.isEmpty ? nil : files)
        let prompt = question.prompt
        onInterrupt?()
        draft = ""
        selection = nil
        files = []
        errorText = nil
        messages.append(question)
        onAsked?(question.text)
        let reply = ChatMessage(role: .assistant, text: "")
        messages.append(reply)
        isResponding = true
        replyID = reply.id
        // From here the person's own input outranks Chirkut's until the answer ends.
        InputArbiter.shared.beginRequest()

        AssistantInstructions.isSpoken = byVoice
        let stream = provider.reply(to: prompt)
        replyTask = Task { [weak self] in
            do {
                for try await text in stream {
                    self?.update(reply.id, text: text)
                    if byVoice { self?.onVoiceProgress?(text) }
                }
                if byVoice, !Task.isCancelled, let self, let answer = self.messages.first(where: { $0.id == reply.id })?.text {
                    self.onVoiceAnswer?(answer)
                }
            } catch is CancellationError {
                // Stopped by the user; keep what arrived.
            } catch {
                self?.fail(reply.id, error)
            }
            let current = self?.replyID == reply.id
            self?.finish(reply.id)
            if byVoice, current { self?.onVoiceEnd?(self?.errorText) }
        }
    }

    /// Stops the reply in progress, keeping what arrived so far.
    public func stop() {
        onInterrupt?()
        replyTask?.cancel()
        // At once, not when the stream notices: an interrupting question is sent right after.
        if let replyID { finish(replyID) }
        replyTask = nil
    }

    /// Starts over: clears the conversation and the provider's memory of it.
    public func newChat() {
        stop()
        messages = []
        selection = nil
        files = []
        chatID = UUID()
        replyID = nil
        errorText = nil
        isResponding = false
        provider.reset()
    }

    /// Switches provider; a new provider starts a new conversation.
    public func use(_ provider: any ChatProvider) {
        guard provider.id != self.provider.id else {
            // The same brain, set up anew (its tools arrived, or were switched off): keep the chat.
            guard !isResponding else { return }
            self.provider = provider
            provider.restore(messages.answered)
            return
        }
        newChat()
        self.provider = provider
    }

    private func update(_ id: UUID, text: String) {
        guard replyID == id, let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].text = text
    }

    private func fail(_ id: UUID, _ error: Error) {
        guard replyID == id else { return }
        errorText = Self.describe(error)
        // Drop an empty reply bubble; keep a partial one.
        if let index = messages.firstIndex(where: { $0.id == id }), messages[index].text.isEmpty {
            messages.remove(at: index)
        }
    }

    private func finish(_ id: UUID) {
        // A reply to a chat that was closed meanwhile changes nothing here.
        guard replyID == id else { return }
        replyID = nil
        isResponding = false
        replyTask = nil
        InputArbiter.shared.endRequest()
        if let index = messages.firstIndex(where: { $0.id == id }), messages[index].text.isEmpty, errorText == nil {
            messages.remove(at: index)
        }
        saveChat()
    }

    static func describe(_ error: Error) -> String {
        let text = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        return "Could not answer: \(text)"
    }
}
