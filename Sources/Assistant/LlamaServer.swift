import BundleTools
import Darwin
import Foundation

/// Runs a downloaded GGUF model with llama.cpp's `llama-server` (MIT) as a separate process, so
/// a model that runs out of memory takes down only that process, never the island.
///
/// Security: it listens on 127.0.0.1 only, on a random free port, behind a random key made per
/// start, so other software on the Mac cannot use it; the web UI is off.
/// Flags verified against `llama-server` build 12359 (Homebrew) on 2026-12-02 and the bundled b12977 on 2026-12-07.
@MainActor
public final class LlamaServer {
    public enum Failure: LocalizedError, Equatable {
        case notInstalled
        case exited(String)
        case timedOut

        public var errorDescription: String? {
            switch self {
            case .notInstalled: "The model engine is missing. Reinstall Chirkut, or run: brew install llama.cpp"
            case .exited(let detail): "The model stopped while loading. \(detail)"
            case .timedOut: "The model took too long to load."
            }
        }
    }

    public struct Endpoint: Equatable, Sendable {
        public let baseURL: URL
        public let key: String
    }

    public static let shared = LlamaServer()

    /// Context window given to the model. Larger costs memory; 8k fits small models comfortably.
    static let contextSize = 8192
    /// Unused models are unloaded after this, giving the memory back.
    static let idleLimit: Duration = .seconds(600)

    private var process: Process?
    var runningPID: pid_t? { process?.isRunning == true ? process?.processIdentifier : nil }
    private var modelPath: String?
    private var endpoint: Endpoint?
    private var idleTask: Task<Void, Never>?

    public static func findBinary() -> URL? {
        // Packaged by scripts/fetch-llama.sh; Homebrew's serves bare debug builds.
        let bundled = Bundle.main.resourceURL.map { resources in
            RunnableCopy.of(resources.appendingPathComponent("llama"), probe: "llama-server", name: "llama",
                            version: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0")
                .appendingPathComponent("llama-server")
        }
        let candidates = [bundled?.path, "/opt/homebrew/bin/llama-server", "/usr/local/bin/llama-server"].compactMap { $0 }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }.map(URL.init(fileURLWithPath:))
    }

    /// Whether the engine starts on this Mac, in words: runs `llama-server --version`, loads no model.
    public static func check() async -> String {
        guard let binary = findBinary() else { return "missing" }
        return await version(of: binary)
    }

    nonisolated static func version(of binary: URL, limit: TimeInterval = 20) async -> String {
        await Task.detached {
            let process = Process()
            process.executableURL = binary
            process.arguments = ["--version"]
            let output = Pipe()
            process.standardOutput = output
            process.standardError = output
            do { try process.run() } catch { return "does not start" }
            let timer = DispatchWorkItem { process.terminate() }
            DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: timer)
            let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            timer.cancel()
            guard process.terminationStatus == 0 else { return "stopped with code \(process.terminationStatus)" }
            let build = text.split(whereSeparator: \.isNewline).first { $0.hasPrefix("version:") }
            return "works" + (build.map { " (\($0.dropFirst(8).trimmingCharacters(in: .whitespaces)))" } ?? "")
        }.value
    }

    /// The arguments for one start. Kept apart so tests can check them.
    ///
    /// `--reasoning off`: the small Qwen models think before answering by default; measured
    /// live, 60 tokens all went to hidden reasoning and the reply was empty. With thinking off,
    /// Qwen3.5 0.8B answered in about 0.1 s at 148 tokens/s on this M5. Not `--reasoning-budget 0`:
    /// it left a stray `</think>` in 29 of 300 replies; `off` in none.
    static func arguments(model: String, port: Int, key: String, vision: String? = nil, adapter: String? = nil) -> [String] {
        ["-m", model, "--host", "127.0.0.1", "--port", String(port), "--api-key", key,
         "--no-webui", "-np", "1", "-c", String(contextSize), "--log-disable", "--reasoning", "off",
         // The engine keeps past prompts to answer faster, up to 8 GB by default: too much next to other apps.
         "--cache-ram", "1024"]
            // The model's eyes, when its vision file sits beside it: images in messages then reach it (look_at_window).
            + (vision.map { ["--mmproj", $0] } ?? ["--no-mmproj"])
            // The tool-call add-on (slice 8.3), when switched on: a LoRA applied on top of the model, vision unchanged.
            + (adapter.map { ["--lora", $0] } ?? [])
    }

    /// The model's name without its quantisation: "gemma-4-E4B-it" for "gemma-4-E4B-it-Q4_K_M.gguf".
    static func baseName(of model: URL) -> String {
        model.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: #"[-.](UD-)?(I?Q[0-9].*|BF16|F16|F32)$"#, with: "", options: [.regularExpression, .caseInsensitive])
    }

    /// The first file beside the model whose name starts with `prefix` and the model's base name.
    private static func companion(_ prefix: String, for model: URL) -> URL? {
        let base = baseName(of: model)
        let folder = model.deletingLastPathComponent()
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return files.sorted().first { $0.hasPrefix(prefix + base) && $0.hasSuffix(".gguf") }.map { folder.appendingPathComponent($0) }
    }

    /// The vision file for a model, if downloaded beside it: "mmproj-gemma-4-E4B-it-F16.gguf" for
    /// "gemma-4-E4B-it-Q4_K_M.gguf" (the model's name without its quantisation).
    static func visionFile(for model: URL) -> URL? { companion("mmproj-", for: model) }

    /// The tool-call add-on: a LoRA adapter trained for this model, placed beside it as
    /// "lora-gemma-4-E4B-it-tools.gguf" for "gemma-4-E4B-it-Q4_K_M.gguf". Named after its base model,
    /// so an adapter never reaches a model it was not trained for (llama-server would refuse to start).
    static func adapterFile(for model: URL) -> URL? { companion("lora-", for: model) }

    /// Off by default. On: the local model starts with its add-on, when one sits beside it.
    public static let adapterKey = "assistant.toolAdapter"

    /// Whether any downloaded model has an add-on beside it, so Settings shows the switch only then.
    public static func anyAdapter(in folder: URL = ModelStore.defaultRoot) -> Bool {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return files.contains { $0.hasPrefix("lora-") && $0.hasSuffix(".gguf") }
    }

    /// The add-on the running model was started with, if any.
    public private(set) static var adapterInUse: String?

    /// Whether the running model can see pictures (started with its vision file).
    public private(set) static var canSee = false

    /// The user's environment without llama.cpp's own variables: `LLAMA_ARG_TOOLS`, for one, would
    /// turn on the server's shell tools.
    static func environment(from parent: [String: String]) -> [String: String] {
        parent.filter { !$0.key.hasPrefix("LLAMA_") }
    }

    /// Starts the server for `model` (or reuses it) and returns where to talk to it.
    public func endpoint(for model: URL) async throws -> Endpoint {
        touch()
        let adapter = UserDefaults.standard.bool(forKey: Self.adapterKey) ? Self.adapterFile(for: model) : nil
        // Switching the add-on on or off restarts the model with or without it on the next use.
        if let endpoint, modelPath == model.path, Self.adapterInUse == adapter?.path, process?.isRunning == true { return endpoint }
        stop()
        guard let binary = Self.findBinary() else { throw Failure.notInstalled }
        let port = try Self.freePort()
        let key = Self.randomKey()
        let process = Process()
        process.executableURL = binary
        let vision = Self.visionFile(for: model)
        process.arguments = Self.arguments(model: model.path, port: port, key: key, vision: vision?.path, adapter: adapter?.path)
        Self.canSee = vision != nil
        Self.adapterInUse = adapter?.path
        process.environment = Self.environment(from: ProcessInfo.processInfo.environment)
        process.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        process.standardError = errors
        try process.run()
        self.process = process
        modelPath = model.path
        Self.recordChild(process.processIdentifier)

        let base = URL(string: "http://127.0.0.1:\(port)")!
        let deadline = Date().addingTimeInterval(120)
        while Date() < deadline {
            if !process.isRunning {
                let tail = String(decoding: errors.fileHandleForReading.availableData.suffix(400), as: UTF8.self)
                stop()
                throw Failure.exited(tail.contains("memory") ? "Not enough memory for this model." : "")
            }
            if await Self.isHealthy(base) {
                let ready = Endpoint(baseURL: base.appendingPathComponent("v1"), key: key)
                endpoint = ready
                return ready
            }
            try await Task.sleep(for: .milliseconds(300))
        }
        stop()
        throw Failure.timedOut
    }

    public func stop() {
        Self.canSee = false
        Self.adapterInUse = nil
        idleTask?.cancel()
        if let process, process.isRunning { process.terminate() }
        process = nil
        modelPath = nil
        endpoint = nil
        Self.recordChild(nil)
    }

    /// Restarts the idle clock; called on every use.
    public func touch() {
        idleTask?.cancel()
        idleTask = Task { [weak self] in
            try? await Task.sleep(for: Self.idleLimit)
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    static func isHealthy(_ base: URL) async -> Bool {
        var request = URLRequest(url: base.appendingPathComponent("health"), timeoutInterval: 2)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    /// A port the kernel says is free right now.
    static func freePort() throws -> Int {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure.exited("No socket.") }
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, length) == 0 && getsockname(fd, $0, &length) == 0
            }
        }
        guard bound else { throw Failure.exited("No free port.") }
        return Int(UInt16(bigEndian: address.sin_port))
    }

    static func randomKey() -> String {
        (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }

    // MARK: - Orphans

    /// The running server's pid, so a crash of Chirkut never leaves a model holding memory: the
    /// next launch stops it (only if it is still a llama-server).
    static var childFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Chirkut/run/llama-server.pid")
    }

    static func recordChild(_ pid: pid_t?) {
        if let pid {
            try? FileManager.default.createDirectory(at: childFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(String(pid).utf8).write(to: childFile, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: childFile)
        }
    }

    /// Every model server Chirkut left behind: the recorded one, and any other running Chirkut's
    /// bundled llama-server whose parent is gone (two were found 2026-12-10, two days old: only
    /// the newer had been recorded). A server another running Chirkut owns has a parent and stays.
    public static func stopOrphans() {
        stopOrphan()
        for pid in allProcesses() where isChirkutOrphan(name: processName(pid), path: executablePath(pid), parent: parentOf(pid)) {
            kill(pid, SIGTERM)
        }
    }

    /// Chirkut's own bundled server (inside an app's Resources/llama), orphaned (its parent is launchd).
    static func isChirkutOrphan(name: String?, path: String?, parent: pid_t?) -> Bool {
        guard name == "llama-server", parent == 1, let path else { return false }
        return path.hasSuffix(".app/Contents/Resources/llama/llama-server") && path.contains("/Chirkut")
    }

    static func allProcesses() -> [pid_t] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return Array(pids.prefix(Int(max(filled, 0)))).filter { $0 > 0 }
    }

    static func executablePath(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    static func parentOf(_ pid: pid_t) -> pid_t? {
        var info = proc_bsdinfo()
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return nil }
        return pid_t(info.pbi_ppid)
    }

    public static func stopOrphan() {
        guard let text = try? String(contentsOf: childFile, encoding: .utf8), let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              processName(pid) == "llama-server" else { recordChild(nil); return }
        kill(pid, SIGTERM)
        recordChild(nil)
    }

    static func processName(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }
}

/// Chat with a downloaded model through `LlamaServer`, in the OpenAI chat format it serves.
public final class LocalModelProvider: ChatProvider {
    public let model: CatalogModel
    private let store: ModelStore
    private var history: [CloudRequests.Turn] = []

    public var id: String { Self.id(for: model) }
    public var displayName: String { "\(model.name) (on this Mac)" }
    public let isOnDevice = true

    public static func id(for model: CatalogModel) -> String { "local-\(model.id)" }

    public init(model: CatalogModel, store: ModelStore = ModelStore()) {
        self.model = model
        self.store = store
    }

    public func status() -> ProviderStatus {
        guard store.isInstalled(model) else { return .unavailable("Download \(model.name) in Settings, On-device models.") }
        guard LlamaServer.findBinary() != nil else { return .unavailable(LlamaServer.Failure.notInstalled.errorDescription ?? "") }
        return .ready
    }

    public func reset() { history = [] }

    public func restore(_ messages: [ChatMessage]) {
        history = messages.map { .init(role: $0.role.rawValue, text: $0.text) }
    }

    public func reply(to prompt: String) -> AsyncThrowingStream<String, Error> {
        history.append(.init(role: "user", text: prompt))
        let turns = history
        let file = store.installedURL(model)
        let name = model.id
        return AsyncThrowingStream { continuation in
            let task = Task { @MainActor [weak self] in
                do {
                    let endpoint = try await LlamaServer.shared.endpoint(for: file)
                    let request = try CloudRequests.openAIChat(baseURL: endpoint.baseURL, key: endpoint.key, model: name,
                                                               history: turns, system: AssistantInstructions.base + AssistantInstructions.aboutUser + " " + AssistantInstructions.now)
                    let full = try await CloudChatProvider.stream(request, service: .openAI, session: .shared) { text in
                        continuation.yield(text)
                    }
                    LlamaServer.shared.touch()
                    self?.history.append(.init(role: "assistant", text: full))
                    continuation.finish()
                } catch {
                    if self?.history.last?.role == "user" { self?.history.removeLast() }
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
