import Foundation

// The assistant's tool-calling core (docs/ASSISTANT-PLAN.md, step A). The loop's shape follows
// FlayrLabs/max (MIT, idea and structure; written from scratch here): stream a turn, run the tool
// calls, append the results, repeat, with a step cap, output truncation and orphan repair.

/// One parameter of a tool, enough for the JSON schemas both API families take.
public struct ToolParameter: Sendable, Equatable {
    public enum Kind: String, Sendable { case string, integer, boolean }
    public let name: String
    public let kind: Kind
    public let description: String
    public let required: Bool

    public init(_ name: String, _ kind: Kind, _ description: String, required: Bool = true) {
        self.name = name; self.kind = kind; self.description = description; self.required = required
    }
}

public struct ToolSpec: Sendable, Equatable {
    /// Read tools run without asking; actions will go through the island's approval card.
    public enum Effect: Sendable { case read, action }
    public let name: String
    public let description: String
    public let parameters: [ToolParameter]
    public let effect: Effect

    public init(name: String, description: String, parameters: [ToolParameter] = [], effect: Effect = .read) {
        self.name = name; self.description = description; self.parameters = parameters; self.effect = effect
    }

    var jsonSchema: [String: Any] {
        var properties: [String: Any] = [:]
        for parameter in parameters {
            properties[parameter.name] = ["type": parameter.kind.rawValue, "description": parameter.description]
        }
        return ["type": "object", "properties": properties,
                "required": parameters.filter(\.required).map(\.name)]
    }

    /// Strict check of parsed arguments against the schema (types and required names).
    func validate(_ arguments: [String: Any]) -> String? {
        for parameter in parameters {
            guard let value = arguments[parameter.name] else {
                if parameter.required { return "missing \(parameter.name)" }
                continue
            }
            let ok: Bool = switch parameter.kind {
            case .string: value is String
            case .integer: (value as? NSNumber).map { CFGetTypeID($0) != CFBooleanGetTypeID() && $0.doubleValue == $0.doubleValue.rounded() } ?? false
            case .boolean: (value as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false
            }
            if !ok { return "\(parameter.name) must be \(parameter.kind.rawValue)" }
        }
        return nil
    }
}

@MainActor
public protocol AgentTool: AnyObject {
    var spec: ToolSpec { get }
    /// The result as text for the model. Throw for a failure the model should hear about.
    func run(_ arguments: [String: Any]) async throws -> String
    /// For actions: what the approval card says will happen, in plain words.
    func summary(_ arguments: [String: Any]) -> String
    /// A reason to refuse before the user is asked (a stale ref, a blocked shortcut), or nil.
    func precheck(_ arguments: [String: Any]) -> String?
}

extension AgentTool {
    public func summary(_ arguments: [String: Any]) -> String { spec.description }
    public func precheck(_ arguments: [String: Any]) -> String? { nil }
}

/// Asks the user before an action runs (the island's approval card). True means go ahead.
public typealias ActionApprover = @MainActor (_ title: String, _ detail: String) async -> Bool

public struct ToolCall: Sendable, Equatable {
    public let id: String
    public let name: String
    /// The arguments as the model wrote them (JSON text).
    public let arguments: String
}

public struct ToolResult: Sendable, Equatable {
    public let callID: String
    public let name: String
    public let content: String
    public let isError: Bool
}

/// The conversation in a provider-neutral form.
public enum AgentMessage: Sendable, Equatable {
    case user(String)
    /// `rawAnthropic`: the turn's content blocks exactly as Claude sent them, echoed back
    /// unchanged (the claude-api reference: never edit an assistant turn).
    case assistant(text: String, calls: [ToolCall], rawAnthropic: Data?)
    case results([ToolResult])
}

/// One model turn, parsed from the stream.
public struct AgentTurn: Sendable, Equatable {
    public var text: String
    public var calls: [ToolCall]
    public var rawAnthropic: Data?
    public var stopReason: String?
}

/// What the runner reports while it works.
public enum AgentEvent: Sendable, Equatable {
    case text(String)
    case toolStarted(name: String, arguments: String)
    case toolFinished(name: String, ok: Bool)
}

@MainActor
public protocol AgentBackend: AnyObject {
    /// Sends the conversation with the tools and streams one turn; `onText` gets the turn's
    /// cumulative text.
    func turn(messages: [AgentMessage], tools: [ToolSpec], system: String,
              onText: @escaping (String) -> Void) async throws -> AgentTurn
}

/// The loop.
@MainActor
public final class AgentRunner {
    public static let maxSteps = 25
    public static let maxToolOutput = 20_000
    public static let toolTimeout: Duration = .seconds(20)

    private let backend: AgentBackend
    let toolsByName: [String: AgentTool]
    let specs: [ToolSpec]
    public private(set) var messages: [AgentMessage] = []
    /// Asked before every action tool. With none set, actions are refused.
    public var approve: ActionApprover?

    public init(backend: AgentBackend, tools: [AgentTool]) {
        self.backend = backend
        self.toolsByName = Dictionary(tools.map { ($0.spec.name, $0) }, uniquingKeysWith: { first, _ in first })
        // Frozen for the whole conversation: changing tools mid-conversation invalidates history.
        self.specs = tools.map(\.spec)
    }

    init(backend: AgentBackend, tools: [AgentTool], specs: [ToolSpec]) {
        self.backend = backend
        self.toolsByName = Dictionary(tools.map { ($0.spec.name, $0) }, uniquingKeysWith: { first, _ in first })
        self.specs = specs
    }

    func restore(_ messages: [AgentMessage]) { self.messages = messages }

    public func reset() { messages = [] }

    /// Drops what tools returned, keeping what was said. A page or the clipboard, left in the
    /// conversation, goes on colouring how a small model talks.
    func forgetReadings() {
        messages = messages.compactMap { message in
            switch message {
            case .user: message
            case .assistant(let text, _, _): text.isEmpty ? nil : .assistant(text: text, calls: [], rawAnthropic: nil)
            case .results: nil
            }
        }
    }

    /// Runs one request to completion. Returns the final answer text.
    /// - Parameter window: about how many characters of earlier conversation the model can hold.
    /// - Parameter only: the tools offered for this request (by name); nil offers all of them.
    /// `note` goes with the question and is not kept; `examples` go before the conversation, and are not kept either. What changes every time belongs there: in the
    /// system prompt it makes a local model read the whole conversation again.
    public func send(_ prompt: String, system: String, only: [String]? = nil, window: Int? = nil, note: String = "", examples: [(String, String)] = [], onEvent: @escaping (AgentEvent) -> Void) async throws -> String {
        let specs = only.map { names in names.compactMap { name in self.specs.first { $0.name == name } } } ?? self.specs
        messages = Self.repaired(messages)
        if let window { messages = Self.fitted(messages, to: window) }
        messages.append(.user(prompt))
        var answer = ""
        for _ in 0..<Self.maxSteps {
            try Task.checkCancellation()
            var sent = messages
            if !note.isEmpty, let asked = sent.lastIndex(where: { if case .user = $0 { true } else { false } }) { sent[asked] = .user(prompt + "\n\n" + note) }
            sent = examples.flatMap { [AgentMessage.user($0.0), .assistant(text: $0.1, calls: [], rawAnthropic: nil)] } + sent
            let turn = try await backend.turn(messages: sent, tools: specs, system: system) { onEvent(.text($0)) }
            // Claude's own blocks go back untouched; other models' text loses a "Chirkut:" label, so
            // the next turn has none to copy.
            messages.append(.assistant(text: turn.rawAnthropic == nil ? SpeakerLabel.removed(turn.text) : turn.text,
                                       calls: turn.calls, rawAnthropic: turn.rawAnthropic))
            answer = turn.text
            guard !turn.calls.isEmpty else { return answer }
            var results: [ToolResult] = []
            for call in turn.calls {
                onEvent(.toolStarted(name: call.name, arguments: call.arguments))
                let result = await execute(call)
                onEvent(.toolFinished(name: call.name, ok: !result.isError))
                results.append(result)
                if Task.isCancelled { break }
            }
            messages.append(.results(results))
            messages = Self.repaired(messages)
        }
        return answer.isEmpty ? "I stopped after \(Self.maxSteps) steps without finishing." : answer
    }

    func execute(_ call: ToolCall) async -> ToolResult {
        func failure(_ text: String) -> ToolResult { ToolResult(callID: call.id, name: call.name, content: text, isError: true) }
        guard let tool = toolsByName[call.name] else { return failure("Unknown tool \(call.name).") }
        let text = call.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed: Any? = text.isEmpty ? [String: Any]() : try? JSONSerialization.jsonObject(with: Data(text.utf8))
        guard let arguments = parsed as? [String: Any] else { return failure("The arguments were not valid JSON; send a JSON object.") }
        if let problem = tool.spec.validate(arguments) { return failure("Invalid arguments: \(problem).") }
        if let problem = tool.precheck(arguments) { return failure(problem) }
        if tool.spec.effect == .action {
            // Outside the tool timeout: the user may take their time to decide.
            guard let approve else { return failure("Actions need the user's approval, which is not available here.") }
            guard await approve(Self.title(for: tool.spec), tool.summary(arguments)) else {
                return ToolResult(callID: call.id, name: call.name,
                                  content: "The user declined. Do not retry; ask what they want instead.", isError: false)
            }
        }
        do {
            let output = try await Self.withTimeout(Self.toolTimeout) { try await tool.run(arguments) }
            return ToolResult(callID: call.id, name: call.name, content: Self.truncate(output), isError: false)
        } catch is TimeoutError {
            return failure("The tool took too long and was stopped.")
        } catch {
            return failure((error as? LocalizedError)?.errorDescription ?? "\(error)")
        }
    }

    /// The card's headline for an action tool, e.g. "create_note" -> "Create note".
    static func title(for spec: ToolSpec) -> String {
        let words = spec.name.replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    static func truncate(_ text: String) -> String {
        guard text.utf8.count > maxToolOutput else { return text }
        let cut = String(decoding: Data(text.utf8.prefix(maxToolOutput)), as: UTF8.self)
        return cut + "\n[cut: \(text.utf8.count - maxToolOutput) more bytes]"
    }

    /// Every tool call gets a result before the next send (Max f462ec3: an orphaned tool call
    /// makes the Anthropic API refuse the conversation for good). Missing results become
    /// "Not run (interrupted)" errors, merged into the results message that follows, if any.
    /// Earlier conversation cut to about `limit` characters for a small local model: old tool
    /// results shrink first (the newest stays, for "tell me more"), then the oldest turns go.
    static func fitted(_ messages: [AgentMessage], to limit: Int) -> [AgentMessage] {
        func size(_ message: AgentMessage) -> Int {
            switch message {
            case .user(let text): text.count
            case .assistant(let text, let calls, _): text.count + calls.reduce(0) { $0 + $1.arguments.count }
            case .results(let results): results.reduce(0) { $0 + $1.content.count }
            }
        }
        var out = messages
        let newest = out.lastIndex { if case .results = $0 { true } else { false } }
        for index in out.indices {
            guard case .results(let results) = out[index] else { continue }
            let keep = index == newest ? limit / 2 : 300
            out[index] = .results(results.map { ToolResult(callID: $0.callID, name: $0.name, content: $0.content.count > keep ? $0.content.prefix(keep) + "… (cut)" : $0.content, isError: $0.isError) })
        }
        while out.reduce(0, { $0 + size($1) }) > limit, let next = out.indices.dropFirst().first(where: { if case .user = out[$0] { true } else { false } }) { out.removeFirst(next) }
        return out
    }

    static func repaired(_ messages: [AgentMessage]) -> [AgentMessage] {
        var out: [AgentMessage] = []
        var index = 0
        while index < messages.count {
            let message = messages[index]
            out.append(message)
            if case .assistant(_, let calls, _) = message, !calls.isEmpty {
                var results: [ToolResult] = []
                if index + 1 < messages.count, case .results(let existing) = messages[index + 1] {
                    results = existing
                    index += 1
                }
                let answered = Set(results.map(\.callID))
                results += calls.filter { !answered.contains($0.id) }.map {
                    ToolResult(callID: $0.id, name: $0.name, content: "Not run (interrupted).", isError: true)
                }
                out.append(.results(results))
            }
            index += 1
        }
        return out
    }

    struct TimeoutError: Error {}

    final class Flag { var raised = false }

    /// Runs `work`, cancelling it after `limit`. Throws `TimeoutError` when the timer fired.
    static func withTimeout(_ limit: Duration, _ work: @escaping @MainActor () async throws -> String) async throws -> String {
        let fired = Flag()
        let task = Task { @MainActor in try await work() }
        let timer = Task { @MainActor in
            try? await Task.sleep(for: limit)
            guard !Task.isCancelled else { return }
            fired.raised = true
            task.cancel()
        }
        defer { timer.cancel() }
        do {
            return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        } catch {
            if fired.raised { throw TimeoutError() }
            throw error
        }
    }
}
