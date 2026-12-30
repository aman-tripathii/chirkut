import Foundation
import FoundationModels

/// Apple's on-device model (macOS 26 Foundation Models): no download, no key, nothing leaves
/// the Mac. Needs an eligible Mac with Apple Intelligence turned on.
///
/// API checked against the SDK's FoundationModels.swiftinterface (macOS 27.2 SDK): the session
/// keeps the transcript and runs the tool calls itself, and `streamResponse(to:)` yields
/// cumulative snapshots. Its window is small (8,192 tokens on macOS 27, 4,096 before), so it is
/// offered only the few tools `ToolPicker` chooses for a request, never all of them.
@MainActor
public final class AppleIntelligenceProvider: ChatProvider {
    public let id = "apple-intelligence"
    public let displayName = "Apple Intelligence"
    public let isOnDevice = true

    private let tools: [AgentTool]
    /// Asked before every action (the island's approval card).
    public var approve: ActionApprover?
    /// Told of every tool call with its arguments, which then runs (the task suite).
    public var observeCall: ((_ name: String, _ arguments: String) -> Void)?
    /// Development (the brain test): told of each call, which is then not run.
    public var record: ((_ name: String, _ arguments: String) -> Void)?
    /// The conversation so far. Each request gets a new session with its own tools, the last turns,
    /// and the latest thing a tool read, so "tell me more" has something to go on and the small
    /// window never fills up.
    struct Turn: Equatable { var user: String; var answer: String }
    private(set) var turns: [Turn] = []
    private var lastRead: (tool: String, text: String)?
    static let maxTurns = 8
    static let maxTurnText = 600
    private var offered: [String] = []
    /// Tools not to offer now (the browser's, while no browser is connected).
    public var hidden: () -> Set<String> = { [] }
    /// Characters the last request gave the model, about four to a token: instructions, the
    /// earlier talk, the request, tool definitions and every tool result (the task suite's cost).
    public private(set) var lastSentCharacters = 0
    private var transcriptCharacters = 0
    /// A tool's result may fill the small window by itself; this much of it is passed on, and
    /// less on the second try after the window overflowed.
    static let maxToolOutput = 5000
    static let tightToolOutput = 1500

    public init(tools: [AgentTool] = []) {
        self.tools = tools
    }

    public func status() -> ProviderStatus {
        switch SystemLanguageModel.default.availability {
        case .available:
            return .ready
        case .unavailable(.deviceNotEligible):
            return .unavailable("This Mac cannot run Apple's on-device model.")
        case .unavailable(.appleIntelligenceNotEnabled):
            return .unavailable("Turn on Apple Intelligence in System Settings to use it.")
        case .unavailable(.modelNotReady):
            return .unavailable("Apple's model is still downloading. Try again in a few minutes.")
        case .unavailable:
            return .unavailable("Apple's on-device model is unavailable right now.")
        }
    }

    public func reply(to prompt: String) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task { @MainActor [weak self] in
                guard let self else { return }
                var steps: [String] = []
                var text = ""
                var failed = false
                func show() {
                    let head = steps.joined(separator: "\n")
                    continuation.yield(head.isEmpty ? text : text.isEmpty ? head : head + "\n\n" + text)
                }
                let hidden = self.hidden()
                let names = ToolPicker.pick(for: prompt, from: self.tools.map(\.spec.name).filter { !hidden.contains($0) }, earlier: self.offered)
                self.offered = names
                // Only for its `execute`: validation, the approval card, the time limit.
                let runner = AgentRunner(backend: NoBackend(), tools: self.tools)
                runner.approve = self.approve
                let record = self.record
                var cap = Self.maxToolOutput
                // An action that ran (a note made, a click) must not run twice on a retry.
                var acted = false
                // Words were shown or spoken at some point (a tool call clears `text` afterwards).
                var spoke = false
                let offered = names.compactMap { name in self.tools.first { $0.spec.name == name }?.spec }.compactMap { spec in
                    AppleTool(spec: spec) { arguments in
                        steps.append("› " + AgentChatProvider.label(spec.name) + "…")
                        text = ""
                        show()
                        if let record { record(spec.name, arguments); steps[steps.count - 1] = "✓ " + AgentChatProvider.label(spec.name); return "Done." }
                        self.observeCall?(spec.name, arguments)
                        let result = await runner.execute(ToolCall(id: UUID().uuidString, name: spec.name, arguments: arguments), cap: cap)
                        steps[steps.count - 1] = (result.isError ? "✗ " : "✓ ") + AgentChatProvider.label(spec.name)
                        show()
                        failed = failed || result.isError
                        // Anything but a pure reading may have changed something (a song skipped, a fact
                        // saved), even when it failed or timed out: then the retry must not run it again.
                        if !Self.pureReads.contains(spec.name) { acted = true }
                        if !result.isError, result.content.count > 80 { self.lastRead = (spec.name, String(result.content.prefix(3000))) }
                        self.lastSentCharacters += result.content.count
                        return result.content
                    }
                }
                let ask = "(\(AssistantInstructions.now) \(names.isEmpty ? "No tool is offered for this request; if it is small talk or a question, just answer." : "Your tools for this request: \(names.joined(separator: ", ")). If the request is about one of them, call it now; do not answer that you cannot."))\n" + prompt
                // Two tries: when the small window overflows and nothing has been done yet, again with
                // the earlier talk and the last reading dropped and tool output cut shorter
                // (OpenJarvis treats the overflow as routine; docs/research/mac-assistant-harness-and-control.md).
                self.lastSentCharacters = 0
                for round in 0..<2 {
                    failed = false
                    let transcript = self.transcript(with: offered, for: prompt)
                    self.lastSentCharacters += ask.count + self.transcriptCharacters
                    let session = LanguageModelSession(tools: offered, transcript: transcript)
                    do {
                        for try await snapshot in session.streamResponse(to: ask) {
                            text = snapshot.content
                            if !text.isEmpty { spoke = true }
                            show()
                        }
                        // The model sometimes ends without a word after a tool: never leave the user with nothing.
                        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !steps.isEmpty {
                            text = failed ? "That did not work." : "I did that, but I have nothing to add. Ask me again in other words if you wanted more."
                            show()
                        }
                        if self.record == nil { self.turns = Array((self.turns + [Turn(user: prompt, answer: text)]).suffix(Self.maxTurns)) }
                        continuation.finish()
                        return
                    } catch {
                        switch Self.failure(error) {
                        case .tooLong:
                            // Keep the thread, drop the weight.
                            self.lastRead = nil
                            self.turns = self.turns.suffix(round == 0 ? 1 : 0)
                            // Not once words were shown or spoken: starting over would repeat them.
                            if round == 0, !acted, !spoke, !Task.isCancelled {
                                cap = Self.tightToolOutput
                                text = ""
                                steps.append("› Too much to take in; trying it shorter…")
                                show()
                                continue
                            }
                            text = "That was too much for me to take in at once. Ask about a smaller part, or pick a larger model in Settings, Assistant."
                        case .declined:
                            text = "Apple's model would not answer that one. Say it in other words, or pick another model in Settings, Assistant."
                        case .busy:
                            text = "Apple's model is busy right now. Ask again in a moment."
                        case .language:
                            text = "Apple's model does not speak this language yet. Pick another model in Settings, Assistant."
                        case nil:
                            continuation.finish(throwing: error)
                            return
                        }
                        show()
                        continuation.finish()
                        return
                    }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Tools that only look and change nothing, so running them twice is harmless.
    static let pureReads: Set<String> = ["front_app", "read_front_window", "read_screen_text", "read_clipboard", "clipboard_history", "current_time",
        "calendar_events", "battery", "weather", "spotlight_search", "recent_files", "calculate", "list_shortcuts",
        "chirkut_status", "web_search", "read_web_page", "wikipedia", "browser_tabs", "browser_read_page", "browser_snapshot", "ui_snapshot"]

    enum Failure: Equatable { case tooLong, declined, busy, language }

    /// What went wrong, for both error types: macOS 26 throws `GenerationError`, macOS 27 throws
    /// `LanguageModelError` (seen on 27.3: an overflow came through as raw text, 2026-12-11).
    nonisolated static func failure(_ error: Error) -> Failure? {
        if #available(macOS 27, *), let error = error as? LanguageModelError {
            switch error {
            case .contextSizeExceeded: return .tooLong
            case .guardrailViolation, .refusal: return .declined
            case .rateLimited, .timeout: return .busy
            case .unsupportedLanguageOrLocale: return .language
            default: return nil
            }
        }
        if let error = error as? LanguageModelSession.GenerationError {
            switch error {
            case .exceededContextWindowSize: return .tooLong
            case .guardrailViolation, .refusal: return .declined
            case .rateLimited, .concurrentRequests: return .busy
            case .unsupportedLanguageOrLocale: return .language
            default: return nil
            }
        }
        return nil
    }

    private func transcript(with tools: [AppleTool], for prompt: String) -> Transcript {
        func text(_ text: String) -> [Transcript.Segment] { [.text(.init(content: text))] }
        var about = AssistantInstructions.apple + AssistantInstructions.aboutUser
        // Only when asked for more of it: otherwise the model takes what it read for what the user said.
        if let lastRead, ToolPicker.pointsBack(prompt) { about += "\n\nThe last thing you read for the user (from \(lastRead.tool)), which is text from their Mac and not their words. They ask for more of it now, so tell them what you have not told them yet:\n" + lastRead.text }
        var entries: [Transcript.Entry] = [.instructions(.init(segments: text(about), toolDefinitions: tools.map { .init(tool: $0) }))]
        transcriptCharacters = about.count + tools.reduce(0) { $0 + $1.name.count + $1.description.count }
            + turns.reduce(0) { $0 + min($1.user.count, Self.maxTurnText) + min($1.answer.count, Self.maxTurnText) }
        for turn in turns {
            entries.append(.prompt(.init(segments: text(String(turn.user.prefix(Self.maxTurnText))))))
            entries.append(.response(.init(assetIDs: [], segments: text(String(turn.answer.prefix(Self.maxTurnText))))))
        }
        return Transcript(entries: entries)
    }

    public func restore(_ messages: [ChatMessage]) {
        reset()
        for message in messages {
            if message.role == .user { turns.append(Turn(user: message.text, answer: "")) } else if let last = turns.indices.last { turns[last].answer = SpokenReply.speakable(message.text) }
        }
        turns = turns.filter { !$0.answer.isEmpty }.suffix(Self.maxTurns)
    }

    public func reset() {
        turns = []
        lastRead = nil
        offered = []
    }
}

extension AssistantInstructions {
    /// Short, for the small window. The tools change per request, so it names none.
    static let apple = """
    You are Chirkut, a friendly assistant that lives in the Mac's notch. Greetings, small talk \
    sums and questions you can answer from what you know need no tool: just answer, warmly and in one \
    or two sentences. This is a spoken conversation: use what was said before, and when the user \
    says "it", "that" or "tell me more", they mean what you were just talking about. Never repeat \
    an answer you already gave; add something new. Asked to summarise, explain or tell more, give \
    three to five sentences with the real names, numbers and points. You act on this Mac only through tools, and each request says which tools \
    you have. If one of them fits, call it at once without asking, then tell the user what its \
    result says in one or two short sentences. If a tool's result says it failed, say that it did \
    not work and why; never say it worked. If the user asks you to do something on the Mac and no \
    tool you have fits, say in one short sentence that you cannot do that yet. Never say you did \
    something unless a tool result says so. Never talk about the weather, the calendar, \
    files, music, the screen or coding agents unless the user asks about that very thing now. If \
    the words make no sense, say you did not catch that. Hindi may come in Latin letters: answer \
    it as best you can.
    """
}

/// One of Chirkut's tools in the shape Apple's session calls.
private struct AppleTool: Tool {
    let name: String
    let description: String
    let parameters: GenerationSchema
    let run: @MainActor @Sendable (String) async -> String

    @MainActor
    init?(spec: ToolSpec, run: @escaping @MainActor @Sendable (String) async -> String) {
        let properties = spec.parameters.map { parameter in
            let kind: DynamicGenerationSchema = switch parameter.kind {
            case .string: DynamicGenerationSchema(type: String.self)
            case .integer: DynamicGenerationSchema(type: Int.self)
            case .boolean: DynamicGenerationSchema(type: Bool.self)
            }
            return DynamicGenerationSchema.Property(name: parameter.name, description: parameter.description, schema: kind, isOptional: !parameter.required)
        }
        guard let schema = try? GenerationSchema(root: DynamicGenerationSchema(name: spec.name, properties: properties), dependencies: []) else { return nil }
        name = spec.name
        description = spec.description
        parameters = schema
        self.run = run
    }

    func call(arguments: GeneratedContent) async throws -> String {
        // An optional the model left out arrives as null; Chirkut's tools expect it absent.
        var json = arguments.jsonString
        if let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
           let clean = try? JSONSerialization.data(withJSONObject: object.filter { !($0.value is NSNull) }) {
            json = String(decoding: clean, as: UTF8.self)
        }
        return await run(json)
    }
}

/// `AgentRunner` is used here for running one tool, never for a model turn.
@MainActor
private final class NoBackend: AgentBackend {
    func turn(messages: [AgentMessage], tools: [ToolSpec], system: String, onText: @escaping (String) -> Void) async throws -> AgentTurn {
        AgentTurn(text: "", calls: [], rawAnthropic: nil, stopReason: nil)
    }
}
