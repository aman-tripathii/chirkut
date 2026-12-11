import Foundation

/// Language models already on this Mac that Chirkut did not download: GGUF files other tools
/// left on disk (Ollama, LM Studio, Hugging Face's CLI, llama.cpp, GPT4All, Jan), and model
/// servers running on this Mac (Ollama, LM Studio, llama-server). A person who pulled a model in
/// the terminal for something else can talk to Chirkut with it, without downloading it again.
///
/// Only folders no macOS privacy prompt guards are read (never Documents, Downloads or Desktop),
/// and only 127.0.0.1 is asked. Files run in Chirkut's own llama-server; servers are used as they are.
public struct FoundModel: Equatable, Sendable, Identifiable, Codable {
    public enum Source: Equatable, Sendable, Codable {
        /// A GGUF file, run by Chirkut's llama-server.
        case file(URL)
        /// A model a server on this Mac serves, in the OpenAI chat format.
        case server(base: URL, model: String)
    }

    public let name: String
    /// Where it came from, in words: "Ollama", "LM Studio", "Hugging Face".
    public let origin: String
    public let source: Source
    /// File size, when known: what it needs in memory, roughly.
    public let bytes: Int64?

    public var id: String {
        switch source {
        case .file(let url): "found-file:" + url.path
        case .server(let base, let model): "found-server:" + base.absoluteString + "#" + model
        }
    }

    public init(name: String, origin: String, source: Source, bytes: Int64?) {
        self.name = name
        self.origin = origin
        self.source = source
        self.bytes = bytes
    }
}

public enum FoundModels {
    public static let idPrefix = "found-"

    /// Folders where tools keep GGUF files, relative to the home folder.
    static let folders: [(path: String, origin: String)] = [
        (".lmstudio/models", "LM Studio"),
        (".cache/lm-studio/models", "LM Studio"),
        (".cache/huggingface/hub", "Hugging Face"),
        ("Library/Caches/llama.cpp", "llama.cpp"),
        (".cache/llama.cpp", "llama.cpp"),
        ("Library/Application Support/nomic.ai/GPT4All", "GPT4All"),
        ("jan/models", "Jan"),
        ("models", "Models folder"),
    ]

    /// Servers that speak the OpenAI format on their usual ports.
    static let servers: [(port: Int, origin: String)] = [(11434, "Ollama"), (1234, "LM Studio"), (8080, "llama-server")]

    /// Everything found, servers first (they run as their owner set them up). A model a server
    /// already serves is not listed again as a file.
    public static func find(home: URL = FileManager.default.homeDirectoryForCurrentUser, session: URLSession = .shared) async -> [FoundModel] {
        async let running = findServers(session: session)
        let files = await Task.detached { findFiles(home: home) }.value
        let served = await running
        let servedNames = Set(served.map { $0.origin + ":" + $0.name })
        return served + files.filter { !servedNames.contains($0.origin + ":" + $0.name) }
    }

    // MARK: Files

    public static func findFiles(home: URL) -> [FoundModel] {
        var found = ollamaFiles(home.appendingPathComponent(".ollama/models"))
        for folder in folders {
            found += ggufFiles(in: home.appendingPathComponent(folder.path), origin: folder.origin)
        }
        var seen = Set<String>()
        return found.filter { seen.insert($0.id).inserted }
    }

    /// Ollama keeps a model as a manifest naming blobs; the model layer is a GGUF file.
    static func ollamaFiles(_ root: URL) -> [FoundModel] {
        let manifests = root.appendingPathComponent("manifests")
        guard let walk = FileManager.default.enumerator(at: manifests, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        var found: [FoundModel] = []
        for case let url as URL in walk {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  let data = try? Data(contentsOf: url),
                  let manifest = try? JSONDecoder().decode(OllamaManifest.self, from: data),
                  let layer = manifest.layers.first(where: { $0.mediaType == "application/vnd.ollama.image.model" }) else { continue }
            let blob = root.appendingPathComponent("blobs").appendingPathComponent(layer.digest.replacingOccurrences(of: ":", with: "-"))
            guard isGGUF(blob) else { continue }
            found.append(FoundModel(name: ollamaName(url), origin: "Ollama", source: .file(blob), bytes: layer.size ?? size(blob)))
        }
        return found.sorted { $0.name < $1.name }
    }

    /// Named the way `ollama list` names it: "registry.ollama.ai/library/llama3.2/3b" is
    /// "llama3.2:3b"; another registry keeps its name: "hf.co/someone/model:Q4_K_M".
    static func ollamaName(_ manifest: URL) -> String {
        let parts = manifest.pathComponents.suffix(4)   // registry, namespace, model, tag
        guard parts.count == 4 else { return manifest.lastPathComponent }
        let (registry, namespace, model, tag) = (parts[parts.startIndex], parts[parts.startIndex + 1], parts[parts.startIndex + 2], parts[parts.startIndex + 3])
        let name = registry != "registry.ollama.ai" ? "\(registry)/\(namespace)/\(model)" : namespace == "library" ? model : "\(namespace)/\(model)"
        return name + ":" + tag
    }

    struct OllamaManifest: Decodable {
        struct Layer: Decodable { let mediaType: String; let digest: String; let size: Int64? }
        let layers: [Layer]
    }

    static func ggufFiles(in root: URL, origin: String) -> [FoundModel] {
        guard let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                                                        options: [.skipsPackageDescendants]) else { return [] }
        var found: [FoundModel] = []
        for case let url as URL in walk {
            if walk.level > 6 { walk.skipDescendants(); continue }
            let name = url.lastPathComponent.lowercased()
            guard name.hasSuffix(".gguf"), !name.contains("mmproj"), !name.contains("embed"), !isLaterShard(name) else { continue }
            // Hugging Face keeps symlinks to blobs; follow them to the real file.
            let file = url.resolvingSymlinksInPath()
            guard isGGUF(file), let bytes = size(file), bytes > 50_000_000 else { continue }
            found.append(FoundModel(name: displayName(url), origin: origin, source: .file(file), bytes: bytes))
        }
        return found.sorted { $0.name < $1.name }
    }

    /// "model-00002-of-00003.gguf": llama-server loads the rest from the first shard.
    static func isLaterShard(_ name: String) -> Bool {
        guard let range = name.range(of: #"-(\d{5})-of-\d{5}\.gguf$"#, options: .regularExpression) else { return false }
        return !name[range].hasPrefix("-00001-")
    }

    static func displayName(_ url: URL) -> String {
        url.deletingPathExtension().lastPathComponent
    }

    /// The first four bytes of every GGUF file are "GGUF".
    static func isGGUF(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 4)) == Data("GGUF".utf8)
    }

    static func size(_ url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
    }

    // MARK: Servers

    public static func findServers(session: URLSession = .shared) async -> [FoundModel] {
        await withTaskGroup(of: [FoundModel].self) { group in
            for server in servers {
                group.addTask { await models(port: server.port, origin: server.origin, session: session) }
            }
            var all: [FoundModel] = []
            for await found in group { all += found }
            return all.sorted { ($0.origin, $0.name) < ($1.origin, $1.name) }
        }
    }

    static func models(port: Int, origin: String, session: URLSession) async -> [FoundModel] {
        let base = URL(string: "http://127.0.0.1:\(port)/v1")!
        var request = URLRequest(url: base.appendingPathComponent("models"))
        request.timeoutInterval = 1.5
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return [] }
        return parseModelList(data).map { FoundModel(name: $0, origin: origin, source: .server(base: base, model: $0), bytes: nil) }
    }

    /// `{"data":[{"id":"llama3.2:3b"}]}`, the OpenAI model list. Embedding models cannot chat.
    static func parseModelList(_ data: Data) -> [String] {
        struct List: Decodable { struct Item: Decodable { let id: String }; let data: [Item] }
        guard let list = try? JSONDecoder().decode(List.self, from: data) else { return [] }
        return list.data.map(\.id).filter { !$0.lowercased().contains("embed") }
    }
}

/// Chat with a found model: a file through Chirkut's llama-server, or a server as it runs.
@MainActor
public final class FoundModelProvider: ChatProvider {
    public let found: FoundModel
    private var history: [CloudRequests.Turn] = []

    public var id: String { found.id }
    public var displayName: String { "\(found.name) (\(found.origin), on this Mac)" }
    public let isOnDevice = true

    public init(found: FoundModel) { self.found = found }

    public func status() -> ProviderStatus {
        switch found.source {
        case .file(let url):
            guard FileManager.default.fileExists(atPath: url.path) else { return .unavailable("\(found.name) is no longer on this Mac. Choose another brain in Settings, Models.") }
            guard LlamaServer.findBinary() != nil else { return .unavailable(LlamaServer.Failure.notInstalled.errorDescription ?? "") }
            return .ready
        case .server: return .ready
        }
    }

    public func reset() { history = [] }

    public func restore(_ messages: [ChatMessage]) {
        history = messages.map { .init(role: $0.role.rawValue, text: $0.text) }
    }

    /// Where to send chat, and the model name the server expects.
    public static func endpoint(_ found: FoundModel) async throws -> (baseURL: URL, key: String, model: String) {
        switch found.source {
        case .file(let url):
            let endpoint = try await LlamaServer.shared.endpoint(for: url)
            return (endpoint.baseURL, endpoint.key, found.name)
        case .server(let base, let model):
            // Local servers take any key; Ollama and LM Studio ignore it.
            return (base, "local", model)
        }
    }

    public func reply(to prompt: String) -> AsyncThrowingStream<String, Error> {
        history.append(.init(role: "user", text: prompt))
        let turns = history, found = found
        return AsyncThrowingStream { continuation in
            let task = Task { @MainActor [weak self] in
                do {
                    let endpoint = try await Self.endpoint(found)
                    let request = try CloudRequests.openAIChat(baseURL: endpoint.baseURL, key: endpoint.key, model: endpoint.model, history: turns,
                                                               system: AssistantInstructions.base + AssistantInstructions.aboutUser + " " + AssistantInstructions.now)
                    let full = try await CloudChatProvider.stream(request, service: .openAI, session: .shared) { continuation.yield($0) }
                    if case .file = found.source { LlamaServer.shared.touch() }
                    self?.history.append(.init(role: "assistant", text: full))
                    continuation.finish()
                } catch {
                    if self?.history.last?.role == "user" { self?.history.removeLast() }
                    continuation.finish(throwing: Self.explain(error, found))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// "Could not connect to the server" says nothing; say which app to open.
    public static func explain(_ error: Error, _ found: FoundModel) -> Error {
        guard case .server = found.source, let url = error as? URLError,
              [.cannotConnectToHost, .networkConnectionLost, .timedOut].contains(url.code) else { return error }
        return ProviderError.notRunning(found.origin)
    }
}
