import Foundation

/// A model backend that survives a bad moment (docs/research/mac-assistant-harness-and-control.md,
/// P0): a temporary failure before any text has arrived is retried with backoff, then, for a cloud
/// model, the turn goes to a model on this Mac. Once text has streamed nothing is retried, because
/// the user may already be reading or hearing it (Bolna's FallbackLLM). A local model never falls
/// back to the cloud: that would send what the user chose to keep on this Mac.
@MainActor
public final class ResilientBackend: AgentBackend {
    /// The model it wraps (settings such as `mustCall` are set on it).
    let primary: AgentBackend
    private let fallback: (() async throws -> (backend: AgentBackend, name: String))?
    /// Told when a retry or the fallback happens, in words for the steps list.
    var onNotice: ((String) -> Void)?
    /// Waits between attempts; replaced in tests.
    var sleep: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    public static let retries = 2

    public init(primary: AgentBackend, fallback: (() async throws -> (backend: AgentBackend, name: String))? = nil) {
        self.primary = primary
        self.fallback = fallback
    }

    public func turn(messages: [AgentMessage], tools: [ToolSpec], system: String,
                     onText: @escaping (String) -> Void) async throws -> AgentTurn {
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
                guard !spoke, !Task.isCancelled, let kind = Self.classify(error), kind == .transient else { throw error }
                if attempt < Self.retries {
                    onNotice?("Trying again")
                    try await sleep(Self.delay(attempt: attempt, error: error))
                }
            }
        }
        if let fallback, let error = lastError, Self.classify(error) == .transient {
            if let (backend, name) = try? await fallback() {
                onNotice?("Answering with \(name) on this Mac")
                return try await backend.turn(messages: messages, tools: tools, system: system, onText: onText)
            }
        }
        throw lastError ?? ProviderError.badResponse
    }

    enum Kind { case transient, permanent }

    /// Temporary (worth another try): rate limits, overloaded or failing servers, timeouts and
    /// dropped connections. Never: wrong key, bad request, refusals, a closed local server.
    nonisolated static func classify(_ error: Error) -> Kind? {
        if let url = error as? URLError {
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
