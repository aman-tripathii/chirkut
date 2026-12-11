import Foundation

/// A model backend that survives a bad moment (docs/research/mac-assistant-harness-and-control.md,
/// P0): a temporary failure before any text has arrived is retried with backoff, then, for a cloud
/// model, the turn goes to a model on this Mac. Once text has streamed nothing is retried, because
/// the user may already be reading or hearing it (Bolna's FallbackLLM). A local model never falls
/// back to the cloud: that would send what the user chose to keep on this Mac.
@MainActor
public final class ResilientBackend: AgentBackend, ToolChoosing {
    /// The model it wraps (settings such as `mustCall` are set on it).
    let primary: AgentBackend
    private let fallback: Fallback?
    /// The primary failed in this request and the fallback took over: later steps go straight there,
    /// rather than waiting out the retries again on every step (the audit of 2026-12-11).
    private var fellBack: AgentBackend?
    /// Turns a raw error into one that says what to do ("Ollama is not running").
    var explain: ((Error) -> Error)?
    /// A model on this Mac: a refused connection means its server is closed or gone, and trying
    /// the same address again cannot help.
    private let isLocal: Bool
    /// Told when a retry or the fallback happens, in words for the steps list.
    var onNotice: ((String) -> Void)?
    /// Waits between attempts; replaced in tests.
    var sleep: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    public static let retries = 2
    /// The local model gets a request its window can hold: this much earlier conversation.
    static let fallbackWindow = 14_000

    /// A model on this Mac to hand the turn to: its name (said before it loads) and how to reach it.
    public struct Fallback {
        public let name: String
        public let make: () async throws -> AgentBackend
        public init(name: String, make: @escaping () async throws -> AgentBackend) { self.name = name; self.make = make }
    }

    public init(primary: AgentBackend, fallback: Fallback? = nil, isLocal: Bool = false) {
        self.primary = primary
        self.fallback = fallback
        self.isLocal = isLocal
    }

    var mustCall: Bool {
        get { (primary as? ToolChoosing)?.mustCall ?? false }
        set { (primary as? ToolChoosing)?.mustCall = newValue; (fellBack as? ToolChoosing)?.mustCall = newValue }
    }
    var forbidTools: Bool {
        get { (primary as? ToolChoosing)?.forbidTools ?? false }
        set { (primary as? ToolChoosing)?.forbidTools = newValue; (fellBack as? ToolChoosing)?.forbidTools = newValue }
    }

    public func turn(messages: [AgentMessage], tools: [ToolSpec], system: String,
                     onText: @escaping (String) -> Void) async throws -> AgentTurn {
        if let fellBack { return try await Self.smaller(fellBack, messages: messages, tools: tools, system: system, onText: onText) }
        var lastError: Error?
        for attempt in 0...Self.retries {
            var spoke = false
            do {
                return try await primary.turn(messages: messages, tools: tools, system: system) { text in
                    if !text.isEmpty { spoke = true }
                    onText(text)
                }
            } catch {
                lastError = error
                guard !spoke, !Task.isCancelled, let kind = Self.classify(error, isLocal: isLocal), kind == .transient else { throw explain?(error) ?? error }
                if attempt < Self.retries {
                    onNotice?("Trying again")
                    try await sleep(Self.delay(attempt: attempt, error: error))
                }
            }
        }
        let error = explain?(lastError ?? ProviderError.badResponse) ?? lastError ?? ProviderError.badResponse
        guard let fallback, let lastError, Self.classify(lastError, isLocal: isLocal) == .transient else { throw error }
        onNotice?("Switching to \(fallback.name) on this Mac")
        // If the local model fails too, the cloud's error is the one worth showing.
        guard let backend = try? await fallback.make() else { throw error }
        (backend as? ToolChoosing)?.forbidTools = forbidTools
        (backend as? ToolChoosing)?.mustCall = mustCall
        fellBack = backend
        do { return try await Self.smaller(backend, messages: messages, tools: tools, system: system, onText: onText) } catch { throw error }
    }

    /// The cloud-sized request cut for a small local model: the recent conversation only, and the
    /// tools the request points at (ToolPicker), not all forty.
    static func smaller(_ backend: AgentBackend, messages: [AgentMessage], tools: [ToolSpec], system: String,
                        onText: @escaping (String) -> Void) async throws -> AgentTurn {
        let asked = messages.last { if case .user = $0 { true } else { false } }.flatMap { if case .user(let text) = $0 { text } else { nil } } ?? ""
        let used = Set(messages.flatMap { message -> [String] in if case .assistant(_, let calls, _) = message { calls.map(\.name) } else { [] } })
        let picked = Set(ToolPicker.pick(for: asked, from: tools.map(\.name), earlier: []))
        // Tools already called stay defined, so the history's calls still make sense to the model.
        let kept = tools.filter { picked.contains($0.name) || used.contains($0.name) }
        let fitted = AgentRunner.repaired(AgentRunner.fitted(messages, to: fallbackWindow))
        return try await backend.turn(messages: fitted, tools: kept, system: system, onText: onText)
    }

    enum Kind { case transient, permanent }

    /// Temporary (worth another try): rate limits, overloaded or failing servers, timeouts and
    /// dropped connections. Never: wrong key, bad request, refusals, a closed local server.
    nonisolated static func classify(_ error: Error, isLocal: Bool = false) -> Kind? {
        if let url = error as? URLError {
            // A local server that refuses the connection is closed or gone: the same address will not answer.
            if isLocal, [.cannotConnectToHost, .networkConnectionLost, .cannotFindHost].contains(url.code) { return .permanent }
            switch url.code {
            case .timedOut, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost,
                 .dnsLookupFailed, .notConnectedToInternet, .secureConnectionFailed:
                return .transient
            default: return .permanent
            }
        }
        guard let provider = error as? ProviderError else { return .permanent }
        switch provider {
        case .http(let status, let message):
            if [408, 409, 425, 429, 500, 502, 503, 504, 529].contains(status) { return .transient }
            // Anthropic reports overload inside a 200 stream as an error event.
            if status == 200, message.lowercased().contains("overloaded") { return .transient }
            return .permanent
        case .missingKey, .noModel, .refused, .badResponse, .notRunning: return .permanent
        }
    }

    /// 0.6 s then 1.8 s, longer after a rate limit, with up to 20% jitter (Codex and the Anthropic
    /// SDK back off exponentially with jitter).
    nonisolated static func delay(attempt: Int, error: Error) -> Duration {
        let rateLimited = (error as? ProviderError).map { if case .http(429, _) = $0 { true } else { false } } ?? false
        let base = (rateLimited ? 2.0 : 0.6) * pow(3, Double(attempt))
        return .milliseconds(Int(base * 1000 * Double.random(in: 1.0...1.2)))
    }
}
