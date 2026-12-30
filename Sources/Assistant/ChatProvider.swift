import Foundation

/// One turn in a conversation.
public struct ChatMessage: Codable, Identifiable, Equatable, Sendable {
    public enum Role: String, Codable, Sendable {
        case user
        case assistant
    }

    public let id: UUID
    public let role: Role
    public var text: String
    /// The selected text a question was about (⌃⌥/). Missing in chats saved before it existed.
    public var selection: Selection?
    /// The files from the shelf a question was about. Missing in chats saved before it existed.
    public var files: [ShelfFile]?

    public init(id: UUID = UUID(), role: Role, text: String, selection: Selection? = nil, files: [ShelfFile]? = nil) {
        self.id = id
        self.role = role
        self.text = text
        self.selection = selection
        self.files = files
    }

    /// What the model saw for this message: the question with its selection and its files.
    public var prompt: String {
        let question = selection?.prompt(text) ?? text
        return files.map { ShelfFile.prompt(question, files: $0) } ?? question
    }
}

/// Whether a provider can answer right now, and if not, why (in words the user can act on).
public enum ProviderStatus: Equatable, Sendable {
    case ready
    case unavailable(String)

    public var isReady: Bool { self == .ready }
}

/// Something that answers chat: Apple's on-device model, a downloaded model, or a cloud API.
///
/// Providers are main-actor bound: they are driven by the chat panel, and some (Apple's
/// `LanguageModelSession`) hold conversation state that must not be touched concurrently.
@MainActor
public protocol ChatProvider: AnyObject {
    var id: String { get }
    var displayName: String { get }
    /// True when the provider runs entirely on this Mac.
    var isOnDevice: Bool { get }

    func status() -> ProviderStatus

    /// Streams the reply to `prompt`. Each element is the full reply so far (cumulative), so a
    /// consumer can always show the latest element as-is.
    func reply(to prompt: String) -> AsyncThrowingStream<String, Error>

    /// Forgets the conversation.
    func reset()

    /// Replaces the conversation with an earlier one, so it can be continued: questions and
    /// answers in turn.
    func restore(_ messages: [ChatMessage])
}

/// The instructions every provider starts from.
public enum AssistantInstructions {
    /// Models do not know the date; asked for the day, one guessed wrong.
    static var now: String { "It is now \(Date().formatted(Date.FormatStyle(date: .complete, time: .shortened, locale: Locale(identifier: "en_US"))))." }

    public static let base = """
    You are Chirkut, a helpful assistant that lives in the Mac's notch. Answer concisely and \
    directly. Use short paragraphs or lists when they help. If you are not sure, say so. You have \
    no tools here: you cannot play or stop music, open, change, send or look up anything on this \
    Mac. Never say you did. When asked to, say in one short sentence that you cannot do that yet.
    """
}
