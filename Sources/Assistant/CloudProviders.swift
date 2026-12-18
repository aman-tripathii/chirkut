import Foundation

/// A cloud service the user brings their own key for.
public enum CloudService: String, CaseIterable, Sendable, Identifiable {
    case anthropic
    case openAI
    case gemini
    case openRouter
    case fireworks
    case bedrock

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .anthropic: "Anthropic (Claude)"
        case .openAI: "OpenAI"
        case .gemini: "Google Gemini"
        case .openRouter: "OpenRouter"
        case .fireworks: "Fireworks AI"
        case .bedrock: "Amazon Bedrock"
        }
    }

    /// Where keys are created, shown in Settings.
    public var keyPage: URL {
        switch self {
        case .anthropic: URL(string: "https://platform.claude.com/settings/keys")!
        case .openAI: URL(string: "https://platform.openai.com/api-keys")!
        case .gemini: URL(string: "https://aistudio.google.com/apikey")!
        case .openRouter: URL(string: "https://openrouter.ai/keys")!
        case .fireworks: URL(string: "https://app.fireworks.ai/settings/users/api-keys")!
        // AWS documents no deep link: Bedrock console, then API keys in the left pane.
        case .bedrock: URL(string: "https://console.aws.amazon.com/bedrock")!
        }
    }

    /// API root. OpenAI, Gemini, OpenRouter, Fireworks and Bedrock speak the OpenAI chat-completions format.
    public var baseURL: URL {
        switch self {
        case .anthropic: URL(string: "https://api.anthropic.com/v1")!
        case .openAI: URL(string: "https://api.openai.com/v1")!
        case .gemini: URL(string: "https://generativelanguage.googleapis.com/v1beta/openai")!
        case .openRouter: URL(string: "https://openrouter.ai/api/v1")!
        case .fireworks: URL(string: "https://api.fireworks.ai/inference/v1")!
        case .bedrock: Bedrock.runtimeURL(region: Bedrock.region)
        }
    }

    /// The model used until the user picks one. Only Anthropic has a fixed default (from the
    /// claude-api reference); the others need a pick from their live model list, because their
    /// model names change too often to hard-code.
    public var defaultModel: String? {
        self == .anthropic ? "claude-opus-5-5" : nil
    }
}

public enum ProviderError: Error, Equatable, LocalizedError {
    case missingKey
    case noModel
    case http(status: Int, message: String)
    case refused(String)
    case badResponse
    /// A model server on this Mac is not running.
    case notRunning(String)

    public var errorDescription: String? {
        switch self {
        case .missingKey: "No API key saved for this provider. Add one in Settings."
        case .noModel: "Pick a model for this provider in Settings."
        case .http(401, _), .http(403, _): "The API key was rejected. Check it in Settings."
        case .http(429, let message): "Rate limited by the provider. \(message)"
        case .http(let status, let message): "The provider returned \(status): \(message)"
        case .refused(let reason): "The model declined this request. \(reason)"
        case .badResponse: "The provider sent a response Chirkut could not read."
        case .notRunning(let app): "\(app) is not running. Open it, then ask again."
        }
    }
}

/// Server-sent events: `event:` and `data:` lines, dispatched on a blank line.
public struct SSEParser: Sendable {
    public struct Event: Equatable, Sendable {
        public let name: String?
        public let data: String
    }

    private var name: String?
    private var data: [String] = []

    public init() {}

    /// Feeds one line (without its newline). Returns an event when a blank line completes one.
    public mutating func feed(_ line: String) -> Event? {
        if line.isEmpty {
            defer { name = nil; data = [] }
            guard !data.isEmpty else { return nil }
            return Event(name: name, data: data.joined(separator: "\n"))
        }
        if line.hasPrefix(":") { return nil } // comment / keep-alive
        let (field, value) = Self.split(line)
        switch field {
        case "event": name = value
        case "data": data.append(value)
        default: break
        }
        return nil
    }

    /// Flushes a final event that was not followed by a blank line.
    public mutating func finish() -> Event? { feed("") }

    private static func split(_ line: String) -> (String, String) {
        guard let colon = line.firstIndex(of: ":") else { return (line, "") }
        var value = line[line.index(after: colon)...]
        if value.hasPrefix(" ") { value = value.dropFirst() }
        return (String(line[..<colon]), String(value))
    }
}

// MARK: - Request building (pure, tested)

enum CloudRequests {
    static let anthropicVersion = "2026-10-21"
    /// Server-side refusal fallback for Claude Opus 5.5 (claude-api reference): on a safety-
    /// classifier decline the API re-runs the request on a fallback model inside the same call.
    static let fallbackBeta = "server-side-fallback-2026-07-01"

    struct Turn: Equatable {
        let role: String
        let text: String
    }

    static func anthropicMessages(key: String, model: String, history: [Turn], system: String) throws -> URLRequest {
        var request = URLRequest(url: CloudService.anthropic.baseURL.appendingPathComponent("messages"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue(anthropicVersion, forHTTPHeaderField: "anthropic-version")
        request.setValue(fallbackBeta, forHTTPHeaderField: "anthropic-beta")
        let body: [String: Any] = [
            "model": model,
            "max_tokens": 64000,
            "stream": true,
            "system": system,
            // Chat is latency-sensitive: low effort keeps replies quick (claude-api reference).
            "output_config": ["effort": "low"],
            "fallbacks": "default",
            "messages": history.map { ["role": $0.role, "content": $0.text] },
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return request
    }

    static func openAIChat(service: CloudService, key: String, model: String, history: [Turn], system: String) throws -> URLRequest {
        try openAIChat(baseURL: service.baseURL, key: key, model: model, history: history, system: system)
    }

    /// The OpenAI chat format against any compatible server (cloud, or llama-server locally).
    static func openAIChat(baseURL: URL, key: String, model: String, history: [Turn], system: String) throws -> URLRequest {
        var request = URLRequest(url: baseURL.appendingPathComponent("chat/completions"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let messages = [["role": "system", "content": system]] + history.map { ["role": $0.role, "content": $0.text] }
        let body: [String: Any] = ["model": model, "stream": true, "messages": messages]
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return request
    }

    static func modelList(service: CloudService, key: String) -> URLRequest {
        var request = URLRequest(url: service.baseURL.appendingPathComponent("models"))
        if service == .anthropic {
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue(anthropicVersion, forHTTPHeaderField: "anthropic-version")
        } else {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    // MARK: Response parsing

    /// What one Anthropic stream event means for the reply.
    enum AnthropicChunk: Equatable {
        case text(String)
        case refused(String)
        case failed(String)
        case ignore
    }

    static func anthropicChunk(_ event: SSEParser.Event) -> AnthropicChunk {
        guard let object = json(event.data) else { return .ignore }
        switch object["type"] as? String {
        case "content_block_delta":
            let delta = object["delta"] as? [String: Any]
            guard delta?["type"] as? String == "text_delta", let text = delta?["text"] as? String else { return .ignore }
            return .text(text)
        case "message_delta":
            let delta = object["delta"] as? [String: Any]
            if delta?["stop_reason"] as? String == "refusal" {
                let details = delta?["stop_details"] as? [String: Any]
                return .refused((details?["explanation"] as? String) ?? "")
            }
            return .ignore
        case "error":
            return .failed(errorMessage(object) ?? "stream error")
        default:
            return .ignore
        }
    }

    /// The text in one OpenAI-format stream chunk; nil for `[DONE]` or chunks without text.
    static func openAIText(_ event: SSEParser.Event) -> String? {
        guard event.data != "[DONE]", let object = json(event.data),
              let choices = object["choices"] as? [[String: Any]],
              let delta = choices.first?["delta"] as? [String: Any]
        else { return nil }
        return delta["content"] as? String
    }

    /// Fireworks documents its model list on the account API, not under the OpenAI-format root, so when
    /// `{base}/models` gives nothing this asks for the public serverless catalog instead.
    static func fireworksCatalog(key: String, pageToken: String? = nil) -> URLRequest {
        var components = URLComponents(string: "https://api.fireworks.ai/v1/accounts/fireworks/models")!
        components.queryItems = [URLQueryItem(name: "pageSize", value: "200")]
            + (pageToken.map { [URLQueryItem(name: "pageToken", value: $0)] } ?? [])
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        return request
    }

    /// Model names from one catalog page (`models[].name`), keeping only the ones served without a
    /// deployment, plus the next page's token.
    static func fireworksModelIDs(_ data: Data) -> (ids: [String], next: String?) {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = object["models"] as? [[String: Any]]
        else { return ([], nil) }
        let ids = items.compactMap { item -> String? in
            guard (item["supportsServerless"] as? Bool) != false else { return nil }
            return item["name"] as? String
        }
        let next = (object["nextPageToken"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return (ids, next)
    }

    /// Bedrock's foundation models that answer on demand, from the control plane (`GET /foundation-models`).
    static func bedrockModels(key: String, region: String) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://bedrock.\(region).amazonaws.com/foundation-models?byOutputModality=TEXT")!)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        return request
    }

    /// Bedrock's cross-region inference profiles (`us.anthropic.…`), which newer models are called through.
    static func bedrockProfiles(key: String, region: String, nextToken: String? = nil) -> URLRequest {
        var components = URLComponents(string: "https://bedrock.\(region).amazonaws.com/inference-profiles")!
        components.queryItems = [URLQueryItem(name: "type", value: "SYSTEM_DEFINED"), URLQueryItem(name: "maxResults", value: "1000")]
            + (nextToken.map { [URLQueryItem(name: "nextToken", value: $0)] } ?? [])
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        return request
    }

    /// Model ids from `modelSummaries`: on-demand text models that are not marked legacy.
    static func bedrockModelIDs(_ data: Data) -> [String] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = object["modelSummaries"] as? [[String: Any]]
        else { return [] }
        return items.compactMap { item in
            guard let id = item["modelId"] as? String else { return nil }
            if let kinds = item["inferenceTypesSupported"] as? [String], !kinds.contains("ON_DEMAND") { return nil }
            if ((item["modelLifecycle"] as? [String: Any])?["status"] as? String) == "LEGACY" { return nil }
            return id
        }
    }

    /// Profile ids from one `inferenceProfileSummaries` page, skipping inactive ones, plus the next token.
    static func bedrockProfileIDs(_ data: Data) -> (ids: [String], next: String?) {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = object["inferenceProfileSummaries"] as? [[String: Any]]
        else { return ([], nil) }
        let ids = items.compactMap { item -> String? in
            if let status = item["status"] as? String, status != "ACTIVE" { return nil }
            return item["inferenceProfileId"] as? String
        }
        let next = (object["nextToken"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return (ids, next)
    }

    static func modelIDs(_ data: Data) -> [String] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = object["data"] as? [[String: Any]]
        else { return [] }
        return items.compactMap { $0["id"] as? String }
    }

    /// `error.message` from either provider family's error body, or AWS's top-level `message`.
    static func errorMessage(_ object: [String: Any]) -> String? {
        if let error = object["error"] as? [String: Any] { return error["message"] as? String }
        if let error = object["error"] as? String { return error }
        // AWS services answer `{"message": …}` (some with a capital M).
        return (object["message"] ?? object["Message"]) as? String
    }

    static func errorMessage(_ data: Data) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = errorMessage(object)
        else { return String(decoding: data.prefix(300), as: UTF8.self) }
        return message
    }

    static func json(_ text: String) -> [String: Any]? {
        guard let data = text.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}

// MARK: - Provider

/// A chat provider backed by a cloud API and the user's own key. Keeps the conversation and
/// resends it each turn (the APIs are stateless).
@MainActor
public final class CloudChatProvider: ChatProvider {
    public let service: CloudService
    public var id: String { "cloud-\(service.rawValue)" }
    public var displayName: String {
        model.map { "\(service.displayName) · \($0)" } ?? service.displayName
    }
    public let isOnDevice = false

    public var model: String?
    private let keychain: KeychainStore
    private let session: URLSession
    private var history: [CloudRequests.Turn] = []

    public init(service: CloudService, model: String?, keychain: KeychainStore = KeychainStore(), session: URLSession = .shared) {
        self.service = service
        self.model = model ?? service.defaultModel
        self.keychain = keychain
        self.session = session
    }

    public func status() -> ProviderStatus {
        guard keychain.contains(service.rawValue) else { return .unavailable("Add a \(service.displayName) API key in Settings.") }
        guard model != nil else { return .unavailable("Pick a \(service.displayName) model in Settings.") }
        return .ready
    }

    public func reset() { history = [] }

    public func restore(_ messages: [ChatMessage]) {
        history = messages.map { .init(role: $0.role.rawValue, text: $0.text) }
    }

    public func reply(to prompt: String) -> AsyncThrowingStream<String, Error> {
        let service = service, model = model, session = session, keychain = keychain
        history.append(.init(role: "user", text: prompt))
        let turns = history

        return AsyncThrowingStream { continuation in
            let task = Task { @MainActor [weak self] in
                do {
                    // Off the main thread: a Keychain dialog must not freeze the notch while it waits.
                    let account = service.rawValue
                    guard let key = try await Task.detached(operation: { try keychain.readChecked(account) }).value else { throw ProviderError.missingKey }
                    guard let model else { throw ProviderError.noModel }
                    let request = service == .anthropic
                        ? try CloudRequests.anthropicMessages(key: key, model: model, history: turns, system: AssistantInstructions.base + AssistantInstructions.aboutUser + " " + AssistantInstructions.now)
                        : try CloudRequests.openAIChat(service: service, key: key, model: model, history: turns, system: AssistantInstructions.base + AssistantInstructions.aboutUser + " " + AssistantInstructions.now)
                    let full = try await Self.stream(request, service: service, session: session) { text in
                        continuation.yield(text)
                    }
                    self?.history.append(.init(role: "assistant", text: full))
                    continuation.finish()
                } catch {
                    // Keep the history consistent: drop the unanswered user turn.
                    if self?.history.last?.role == "user" { self?.history.removeLast() }
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Sends `request` and calls `onText` with the cumulative reply. Returns the final text.
    static func stream(
        _ request: URLRequest, service: CloudService, session: URLSession,
        onText: (String) -> Void
    ) async throws -> String {
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw ProviderError.badResponse }
        guard http.statusCode == 200 else {
            var body = Data()
            for try await byte in bytes { body.append(byte); if body.count > 64_000 { break } }
            throw ProviderError.http(status: http.statusCode, message: CloudRequests.errorMessage(body))
        }

        var parser = SSEParser()
        var text = ""
        func handle(_ event: SSEParser.Event) throws {
            if service == .anthropic {
                switch CloudRequests.anthropicChunk(event) {
                case .text(let piece): text += piece; onText(text)
                case .refused(let reason): throw ProviderError.refused(reason)
                case .failed(let message): throw ProviderError.http(status: 200, message: message)
                case .ignore: break
                }
            } else if let piece = CloudRequests.openAIText(event) {
                text += piece
                onText(text)
            }
        }
        for try await line in bytes.lines {
            try Task.checkCancellation()
            if let event = parser.feed(line) { try handle(event) }
            // `lines` drops the blank separator lines, so dispatch on each data line too.
            if line.hasPrefix("data:"), let event = parser.feed("") { try handle(event) }
        }
        if let event = parser.finish() { try handle(event) }
        return text
    }

    /// The model ids the key can use, from the provider's live list.
    public static func availableModels(for service: CloudService, keychain: KeychainStore = KeychainStore(), session: URLSession = .shared) async throws -> [String] {
        let account = service.rawValue
        guard let key = try await Task.detached(operation: { try keychain.readChecked(account) }).value else { throw ProviderError.missingKey }
        if service == .bedrock { return try await bedrockModels(key: key, region: Bedrock.region, session: session) }
        let (data, response) = try await session.data(for: CloudRequests.modelList(service: service, key: key))
        guard let http = response as? HTTPURLResponse else { throw ProviderError.badResponse }
        let listed = http.statusCode == 200 ? CloudRequests.modelIDs(data) : []
        if service == .fireworks, listed.isEmpty {
            return try await fireworksCatalog(key: key, session: session)
        }
        guard http.statusCode == 200 else {
            throw ProviderError.http(status: http.statusCode, message: CloudRequests.errorMessage(data))
        }
        return listed.sorted()
    }

    /// Bedrock has no `/models` on its chat endpoint: models and inference profiles come from the control
    /// plane. Either list alone is enough; only when both fail is the first error shown (a typed id still works).
    static func bedrockModels(key: String, region: String, session: URLSession) async throws -> [String] {
        func fetch(_ request: URLRequest) async throws -> Data {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw ProviderError.badResponse }
            guard http.statusCode == 200 else {
                throw ProviderError.http(status: http.statusCode, message: CloudRequests.errorMessage(data))
            }
            return data
        }
        var ids: [String] = []
        var failure: Error?
        do { ids += CloudRequests.bedrockModelIDs(try await fetch(CloudRequests.bedrockModels(key: key, region: region))) } catch { failure = error }
        do {
            var token: String?
            for _ in 0..<10 {
                let page = CloudRequests.bedrockProfileIDs(try await fetch(CloudRequests.bedrockProfiles(key: key, region: region, nextToken: token)))
                ids += page.ids
                guard let next = page.next else { break }
                token = next
            }
        } catch { failure = failure ?? error }
        if ids.isEmpty, let failure { throw failure }
        return Array(Set(ids)).sorted()
    }

    /// Every page of the Fireworks serverless catalog, capped so a runaway token cannot loop forever.
    static func fireworksCatalog(key: String, session: URLSession) async throws -> [String] {
        var ids: [String] = []
        var token: String?
        for _ in 0..<10 {
            let (data, response) = try await session.data(for: CloudRequests.fireworksCatalog(key: key, pageToken: token))
            guard let http = response as? HTTPURLResponse else { throw ProviderError.badResponse }
            guard http.statusCode == 200 else {
                throw ProviderError.http(status: http.statusCode, message: CloudRequests.errorMessage(data))
            }
            let page = CloudRequests.fireworksModelIDs(data)
            ids += page.ids
            guard let next = page.next else { break }
            token = next
        }
        return ids.sorted()
    }
}

/// A model id the user typed instead of picking from the provider's list (any id the provider
/// accepts, including ones its list leaves out, such as a private deployment).
public enum TypedModel {
    /// The id to use, or nil when the text cannot be one: empty, spaces inside, or absurdly long.
    public static func normalize(_ text: String) -> String? {
        let id = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, id.count <= 200, !id.contains(where: \.isWhitespace) else { return nil }
        return id
    }

    /// The model to keep after the list is refreshed. A typed id stays even when the list lacks it;
    /// a picked id that vanished falls back to the default, then the first listed model.
    public static func afterRefresh(current: String?, typed: Bool, listed: [String], fallback: String?) -> String? {
        if let current, typed || listed.contains(current) { return current }
        return fallback.flatMap { listed.contains($0) ? $0 : nil } ?? listed.first ?? current
    }

    /// The popup's choices: the live list, with the model in use added when the list lacks it.
    public static func options(listed: [String], current: String?) -> [String] {
        guard let current, !listed.contains(current) else { return listed }
        return [current] + listed
    }
}

/// Amazon Bedrock's region. A Bedrock key is sent as a Bearer token to the OpenAI-format endpoint in that region;
/// short-term keys only work in the region they were made in.
public enum Bedrock {
    public static let regionKey = "assistant.bedrock.region"
    public static let defaultRegion = "us-east-1"
    /// The regions offered in Settings. Any valid region name can also be stored.
    public static let regions = ["us-east-1", "us-east-2", "us-west-2", "ca-central-1", "eu-central-1", "eu-west-1",
                                 "eu-west-2", "eu-west-3", "eu-north-1", "ap-south-1", "ap-northeast-1", "ap-northeast-2",
                                 "ap-southeast-1", "ap-southeast-2", "sa-east-1"]

    public static var region: String {
        get { valid(UserDefaults.standard.string(forKey: regionKey)) ?? defaultRegion }
        set { UserDefaults.standard.set(valid(newValue) ?? defaultRegion, forKey: regionKey) }
    }

    /// A region name such as `us-east-1` or `us-gov-west-1`; anything else could put text into the host name.
    public static func valid(_ text: String?) -> String? {
        guard let text, text.range(of: #"^[a-z]{2}(-gov)?-[a-z]+-[0-9]$"#, options: .regularExpression) != nil else { return nil }
        return text
    }

    public static func runtimeURL(region: String) -> URL {
        URL(string: "https://bedrock-runtime.\(valid(region) ?? defaultRegion).amazonaws.com/openai/v1")!
    }
}
