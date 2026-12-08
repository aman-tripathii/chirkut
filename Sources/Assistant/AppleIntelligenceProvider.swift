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
    /// Development (the brain test): told of each call, which is then not run.
    public var record: ((_ name: String, _ arguments: String) -> Void)?
    /// The conversation so far; each request gets a new session with its own tools.
    private var transcript: Transcript?
    private var earlier: String?
    private var offered: [String] = []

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
                func show() {
                    let head = steps.joined(separator: "\n")
                    continuation.yield(head.isEmpty ? text : text.isEmpty ? head : head + "\n\n" + text)
                }
                let names = ToolPicker.pick(for: prompt, from: self.tools.map(\.spec.name), earlier: self.offered)
                self.offered = names
                // Only for its `execute`: validation, the approval card, the time limit.
                let runner = AgentRunner(backend: NoBackend(), tools: self.tools)
                runner.approve = self.approve
                let record = self.record
                let offered = names.compactMap { name in self.tools.first { $0.spec.name == name }?.spec }.compactMap { spec in
                    AppleTool(spec: spec) { arguments in
                        steps.append("› " + AgentChatProvider.label(spec.name) + "…")
                        text = ""
                        show()
                        if let record { record(spec.name, arguments); steps[steps.count - 1] = "✓ " + AgentChatProvider.label(spec.name); return "Done." }
                        let result = await runner.execute(ToolCall(id: UUID().uuidString, name: spec.name, arguments: arguments))
                        steps[steps.count - 1] = (result.isError ? "✗ " : "✓ ") + AgentChatProvider.label(spec.name)
                        show()
                        return result.content
                    }
                }
                let session: LanguageModelSession
                if let transcript = self.transcript {
                    session = LanguageModelSession(tools: offered, transcript: transcript)
                } else {
                    session = LanguageModelSession(tools: offered, instructions: AssistantInstructions.apple + (self.earlier.map { "\n\nEarlier in this conversation:\n" + $0 } ?? ""))
                }
                do {
                    for try await snapshot in session.streamResponse(to: "(\(AssistantInstructions.now) \(names.isEmpty ? "You have no tools for this request." : "Your tools for this request: \(names.joined(separator: ", ")). Use one if it fits."))\n" + prompt) {
                        text = snapshot.content
                        show()
                    }
                    self.transcript = session.transcript
                    continuation.finish()
                } catch {
                    // A full window, or a transcript the next tools do not fit: start clean next time.
                    self.transcript = nil
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// The session takes no earlier turns as such, so they go into its instructions, newest kept:
    /// the on-device model's window is small.
    public func restore(_ messages: [ChatMessage]) {
        transcript = nil
        offered = []
        earlier = String(messages.map { "\($0.role == .user ? "User" : "You"): \($0.text)" }.joined(separator: "\n").suffix(4000))
    }

    public func reset() {
        transcript = nil
        earlier = nil
        offered = []
    }
}

extension AssistantInstructions {
    /// Short, for the small window. The tools change per request, so it names none.
    static let apple = """
    You are Chirkut, a helpful assistant that lives in the Mac's notch. You act on this Mac only \
    through tools. Each request says which tools you have. If one of them fits, call it at once \
    without asking, then tell the user what its result says in one or two short sentences. If the \
    request says you have no tools and it asks you to do something on the Mac, say in one short \
    sentence that you cannot do that yet. Never say you did something unless a tool result says \
    so. Answer questions concisely and directly. If you are not sure, say so.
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
