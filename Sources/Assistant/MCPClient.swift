import CryptoKit
import Foundation

// Phase 7, slice 7.5: tools from MCP servers the user adds, through a small client written here (the owner's choice,
// 2026-12-17: no SDK, so swift-nio, swift-crypto and Yams stay out of the app). Only what Chirkut needs: a local server
// started as a process, newline-delimited JSON-RPC 2.0 over its stdin and stdout, `initialize`, `tools/list` and
// `tools/call` (MCP specification, stdio transport).
// A server's tool descriptions are instructions the model reads, written by someone else, and a server can change
// them at any time ("rug pull"). So each tool is pinned: SHA-256 over its name, description and input schema. A tool
// is offered only when its fingerprint matches one the user approved; a changed one disappears until approved again.

/// One server from mcp.json: `{"servers": {"files": {"command": "/usr/local/bin/x", "args": ["--root", "~/Notes"]}}}`.
public struct MCPServerConfig: Codable, Equatable, Sendable {
    public var command: String
    public var args: [String]
    public var env: [String: String]

    public init(command: String, args: [String] = [], env: [String: String] = [:]) {
        self.command = command; self.args = args; self.env = env
    }

    enum CodingKeys: String, CodingKey { case command, args, env }
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        command = try container.decode(String.self, forKey: .command)
        args = try container.decodeIfPresent([String].self, forKey: .args) ?? []
        env = try container.decodeIfPresent([String: String].self, forKey: .env) ?? [:]
    }

    /// Reads ~/Library/Application Support/Chirkut/mcp.json; none, or a broken file, means no servers.
    public static func load(from url: URL = MCPServerConfig.file) -> [String: MCPServerConfig] {
        struct File: Codable { var servers: [String: MCPServerConfig] }
        guard let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode(File.self, from: data))?.servers ?? [:]
    }

    public static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Chirkut/mcp.json")
    }
}

/// A tool a server offers, with its fingerprint.
public struct MCPTool: Equatable, Sendable {
    public let server: String
    public let name: String
    public let description: String
    /// The input schema as the server sent it (JSON text), for the parameters and the fingerprint.
    public let schema: String

    /// SHA-256 of the name, description and schema, keys sorted: what the user approves.
    public var fingerprint: String {
        let canonical = MCPWire.canonical(["name": name, "description": description, "schema": schema])
        return SHA256.hash(data: Data(canonical.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// What the user approved, per server: tool name to fingerprint. Kept in UserDefaults (no secrets in it).
public struct MCPPins {
    let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private func key(_ server: String) -> String { "mcp.pins." + server }

    public func approved(_ server: String) -> [String: String] {
        defaults.dictionary(forKey: key(server)) as? [String: String] ?? [:]
    }

    /// Approves these tools exactly as they are now.
    public func approve(_ tools: [MCPTool]) {
        for (server, list) in Dictionary(grouping: tools, by: \.server) {
            var pins = approved(server)
            for tool in list { pins[tool.name] = tool.fingerprint }
            defaults.set(pins, forKey: key(server))
        }
    }

    public enum State: Equatable, Sendable { case approved, new, changed }

    public func state(of tool: MCPTool) -> State {
        guard let pinned = approved(tool.server)[tool.name] else { return .new }
        return pinned == tool.fingerprint ? .approved : .changed
    }
}

/// The JSON-RPC wire, kept apart from the process so it can be tested without one.
enum MCPWire {
    static let protocolVersion = "2025-06-18"

    static func canonical(_ object: Any) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    static func request(id: Int, method: String, params: [String: Any]) -> Data {
        Data((canonical(["jsonrpc": "2.0", "id": id, "method": method, "params": params]) + "\n").utf8)
    }

    static func notification(_ method: String) -> Data {
        Data((canonical(["jsonrpc": "2.0", "method": method]) + "\n").utf8)
    }

    /// The tools in a `tools/list` result.
    static func tools(server: String, from result: [String: Any]) -> [MCPTool] {
        (result["tools"] as? [[String: Any]] ?? []).compactMap { tool in
            guard let name = tool["name"] as? String, !name.isEmpty else { return nil }
            return MCPTool(server: server, name: name, description: tool["description"] as? String ?? "",
                           schema: canonical(tool["inputSchema"] ?? ["type": "object"]))
        }
    }

    /// The text of a `tools/call` result: its text parts joined; isError makes it a failure.
    static func text(from result: [String: Any]) -> (text: String, isError: Bool) {
        let parts = (result["content"] as? [[String: Any]] ?? []).compactMap { part -> String? in
            part["type"] as? String == "text" ? part["text"] as? String : "[\(part["type"] as? String ?? "content") left out]"
        }
        return (parts.joined(separator: "\n"), result["isError"] as? Bool ?? false)
    }
}

/// One running server. Requests go one at a time; each waits for the reply with the same id.
public final class MCPConnection: @unchecked Sendable {
    public let name: String
    let process = Process()
    private let input = Pipe(), output = Pipe()
    private let lock = NSLock()
    private var buffer = Data()
    /// Replies travel as the raw JSON of their result (Sendable); callers parse them.
    private var waiting: [Int: CheckedContinuation<Data, Error>] = [:]
    private var nextID = 1
    static let timeout: Duration = .seconds(30)

    public struct Failure: LocalizedError {
        public let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    /// Starts the server and completes the handshake.
    public static func start(name: String, config: MCPServerConfig) async throws -> MCPConnection {
        let connection = MCPConnection(name: name)
        try connection.launch(config)
        _ = try await connection.call("initialize", ["protocolVersion": MCPWire.protocolVersion, "capabilities": [:] as [String: Any],
                                                    "clientInfo": ["name": "Chirkut", "version": "1"]])
        connection.send(MCPWire.notification("notifications/initialized"))
        return connection
    }

    init(name: String) { self.name = name }

    private func launch(_ config: MCPServerConfig) throws {
        process.executableURL = URL(fileURLWithPath: (config.command as NSString).expandingTildeInPath)
        process.arguments = config.args.map { ($0 as NSString).expandingTildeInPath }
        // A small, known environment: the server gets PATH and HOME and what the user listed, not Chirkut's own.
        var env = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin", "HOME": NSHomeDirectory()]
        env.merge(config.env) { _, listed in listed }
        process.environment = env
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self else { return }
            if data.isEmpty { self.failAll(Failure("\(self.name) stopped.")); handle.readabilityHandler = nil; return }
            self.receive(data)
        }
        process.terminationHandler = { [weak self] _ in self?.failAll(Failure("\(self?.name ?? "The server") stopped.")) }
        do { try process.run() } catch { throw Failure("Could not start \(name): \(error.localizedDescription)") }
    }

    private func send(_ data: Data) { try? input.fileHandleForWriting.write(contentsOf: data) }

    private func receive(_ data: Data) {
        lock.lock()
        buffer.append(data)
        var replies: [(CheckedContinuation<Data, Error>, Result<Data, Error>)] = []
        while let end = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<end]
            buffer = Data(buffer[(end + 1)...])
            guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let id = object["id"] as? Int, let continuation = waiting.removeValue(forKey: id) else { continue }
            if let error = object["error"] as? [String: Any] {
                replies.append((continuation, .failure(Failure(error["message"] as? String ?? "The server returned an error."))))
            } else {
                let result = (try? JSONSerialization.data(withJSONObject: object["result"] as? [String: Any] ?? [:])) ?? Data("{}".utf8)
                replies.append((continuation, .success(result)))
            }
        }
        lock.unlock()
        for (continuation, result) in replies { continuation.resume(with: result) }
    }

    private func failAll(_ error: Error) {
        lock.lock()
        let all = waiting.values
        waiting = [:]
        lock.unlock()
        for continuation in all { continuation.resume(throwing: error) }
    }

    func call(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
        let id = lock.withLock { () -> Int in
            defer { nextID += 1 }
            return nextID
        }
        let data = try await exchange(id: id, request: MCPWire.request(id: id, method: method, params: params))
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    /// Sends request `id` and waits for its reply's result.
    private func exchange(id: Int, request: Data) async throws -> Data {
        let timer = Task { [weak self] in
            try await Task.sleep(for: Self.timeout)
            guard let self else { return }
            let continuation = self.lock.withLock { self.waiting.removeValue(forKey: id) }
            continuation?.resume(throwing: Failure("\(self.name) did not answer in time."))
        }
        defer { timer.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            lock.withLock { waiting[id] = continuation }
            send(request)
        }
    }

    public func tools() async throws -> [MCPTool] {
        MCPWire.tools(server: name, from: try await call("tools/list", [:]))
    }

    /// `arguments`: a JSON object as text (it crosses from the main actor).
    public func callTool(_ tool: String, arguments: String) async throws -> (text: String, isError: Bool) {
        let parsed = (try? JSONSerialization.jsonObject(with: Data(arguments.utf8)) as? [String: Any]) ?? [:]
        return MCPWire.text(from: try await call("tools/call", ["name": tool, "arguments": parsed]))
    }

    public func stop() {
        output.fileHandleForReading.readabilityHandler = nil
        if process.isRunning { process.terminate() }
    }
}

/// An approved MCP tool, offered to the model. Every call asks first: what a server's tool does is the server's word.
@MainActor
public final class MCPAgentTool: AgentTool {
    public let spec: ToolSpec
    let tool: MCPTool
    let call: (_ arguments: String) async throws -> (text: String, isError: Bool)

    /// `call` gets the arguments as JSON text.
    public init(tool: MCPTool, call: @escaping (_ arguments: String) async throws -> (text: String, isError: Bool)) {
        self.tool = tool
        self.call = call
        self.spec = ToolSpec(name: Self.name(server: tool.server, tool: tool.name),
                             description: "(From the \(tool.server) tool server) " + String(tool.description.prefix(600)),
                             parameters: Self.parameters(tool.schema), effect: .action)
    }

    /// "mcp_<server>_<tool>", letters, digits and underscores, at most 64 characters (what the APIs accept).
    static func name(server: String, tool: String) -> String {
        let raw = "mcp_\(server)_\(tool)".lowercased().map { $0.isLetter || $0.isNumber ? $0 : "_" }
        return String(String(raw).prefix(64))
    }

    /// String, integer and boolean properties map directly; anything else is passed as JSON text.
    static func parameters(_ schema: String) -> [ToolParameter] {
        guard let object = try? JSONSerialization.jsonObject(with: Data(schema.utf8)) as? [String: Any],
              let properties = object["properties"] as? [String: [String: Any]] else { return [] }
        let required = Set(object["required"] as? [String] ?? [])
        return properties.keys.sorted().map { key in
            let property = properties[key] ?? [:]
            let kind: ToolParameter.Kind = switch property["type"] as? String {
            case "integer": .integer
            case "boolean": .boolean
            default: .string
            }
            let note = ["string", "integer", "boolean"].contains(property["type"] as? String ?? "string") ? "" : " (as JSON)"
            return ToolParameter(key, kind, String((property["description"] as? String ?? key).prefix(200)) + note, required: required.contains(key))
        }
    }

    public func summary(_ arguments: [String: Any]) -> String {
        "Use \(tool.name) from the \(tool.server) tool server: " + String(MCPWire.canonical(arguments).prefix(200))
    }

    public func run(_ arguments: [String: Any]) async throws -> String {
        // A "(as JSON)" parameter comes back as JSON, not a string.
        var sent = arguments
        if let object = try? JSONSerialization.jsonObject(with: Data(tool.schema.utf8)) as? [String: Any],
           let properties = object["properties"] as? [String: [String: Any]] {
            for (key, property) in properties where !["string", "integer", "boolean", nil].contains(property["type"] as? String) {
                if let text = sent[key] as? String, let parsed = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed]) { sent[key] = parsed }
            }
        }
        let (text, isError) = try await call(MCPWire.canonical(sent))
        if isError { throw ToolFailure(String(text.prefix(500))) }
        return Untrusted.wrap(text, from: "the \(tool.server) tool server")
    }
}

/// The user's servers: started once, their approved tools offered, the rest waiting for approval in Settings.
@MainActor
public final class MCPHub {
    public private(set) var connections: [String: MCPConnection] = [:]
    /// Every tool the servers offer now, approved or not, for Settings.
    public private(set) var listed: [MCPTool] = []
    public private(set) var problems: [String: String] = [:]
    public let pins: MCPPins

    public init(pins: MCPPins = MCPPins()) { self.pins = pins }

    /// Starts every configured server (again) and lists its tools.
    public func refresh(_ configs: [String: MCPServerConfig] = MCPServerConfig.load()) async {
        stop()
        problems = [:]
        var all: [MCPTool] = []
        for (name, config) in configs.sorted(by: { $0.key < $1.key }) {
            do {
                let connection = try await MCPConnection.start(name: name, config: config)
                connections[name] = connection
                all += try await connection.tools()
            } catch {
                problems[name] = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            }
        }
        listed = all
    }

    /// Tools the model may use: approved and unchanged.
    public var agentTools: [AgentTool] {
        listed.filter { pins.state(of: $0) == .approved }.compactMap { tool in
            guard let connection = connections[tool.server] else { return nil }
            return MCPAgentTool(tool: tool) { arguments in try await connection.callTool(tool.name, arguments: arguments) }
        }
    }

    /// Tools waiting for the user: new ones and changed ones.
    public var waiting: [MCPTool] { listed.filter { pins.state(of: $0) != .approved } }

    public func approve(server: String) { pins.approve(listed.filter { $0.server == server }) }

    public func stop() {
        connections.values.forEach { $0.stop() }
        connections = [:]
    }
}
