import Foundation
import WasmKit
import WasmKitWASI

// Phase 7, slice 7.5: a pure-compute code tool. A 4B model is unreliable at long arithmetic and at sorting,
// grouping or reformatting a table by hand; a few lines of JavaScript are not. The script runs in QuickJS-ng
// compiled to WASI (MIT, fetched and pinned by scripts/fetch-quickjs.sh), on WasmKit (MIT), inside this process:
// - no file system: the WASI bridge has no preopened folders, so there is nothing to open;
// - no network: WASI preview 1 has no sockets;
// - QuickJS's own memory limit, and a time limit the engine enforces (epoch interruption at every loop header and
//   function entry), so an endless loop is stopped rather than spinning forever.
// It changes nothing outside itself, so it runs without asking (a reading tool).

@MainActor
final class RunJavaScriptTool: AgentTool {
    let spec = ToolSpec(name: "run_javascript",
                        description: "Runs a short JavaScript program for exact calculation or for reshaping text and data: sums, percentages, dates, sorting, grouping, counting. It has no files, no network and no access to the Mac. Print the result with console.log; that output is what you get back.",
                        parameters: [ToolParameter("code", .string, "The JavaScript to run")])
    let wasm: URL?

    init(wasm: URL? = RunJavaScriptTool.bundled) { self.wasm = wasm }

    /// The QuickJS-ng build in the app bundle (or CHIRKUT_QJS in development and tests).
    static var bundled: URL? {
        if let path = ProcessInfo.processInfo.environment["CHIRKUT_QJS"] { return URL(fileURLWithPath: path) }
        return Bundle.main.resourceURL.map { $0.appendingPathComponent("quickjs/qjs-wasi.wasm") }
            .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    func precheck(_ arguments: [String: Any]) -> String? {
        wasm == nil ? "The JavaScript sandbox is not installed in this build." : nil
    }

    func run(_ arguments: [String: Any]) async throws -> String {
        guard let wasm else { throw ToolFailure("The JavaScript sandbox is not installed in this build.") }
        let code = arguments["code"] as? String ?? ""
        let result = try await Task.detached(priority: .userInitiated) { try JavaScriptSandbox.run(code, wasm: wasm) }.value
        var text = result.output.isEmpty ? "(nothing printed; use console.log)" : result.output
        if !result.errors.isEmpty { text += "\nErrors:\n" + result.errors }
        if result.exitCode != 0 { text = "The program failed (exit \(result.exitCode)).\n" + text }
        return text
    }
}

/// QuickJS-ng on WasmKit, one program per run, nothing shared between runs.
enum JavaScriptSandbox {
    static let timeLimit: Duration = .seconds(5)
    static let memoryLimit = "64M"
    static let outputLimit = 20_000

    struct Result: Sendable {
        let output: String
        let errors: String
        let exitCode: UInt32
    }

    struct Timeout: LocalizedError {
        var errorDescription: String? { "The program ran longer than \(JavaScriptSandbox.timeLimit.components.seconds) seconds and was stopped." }
    }

    /// Parsing the 1.5 MB engine takes about a second: done once per file, then reused (each run still gets
    /// its own store and instance, so nothing a program leaves behind reaches the next).
    nonisolated(unsafe) private static var cache: (path: String, module: Module)?
    private static let cacheLock = NSLock()

    static func parsed(_ wasm: URL) throws -> Module {
        try cacheLock.withLock {
            if let cache, cache.path == wasm.path { return cache.module }
            let module = try parseWasm(filePath: .init(wasm.path))
            cache = (wasm.path, module)
            return module
        }
    }

    static func run(_ code: String, wasm: URL) throws -> Result {
        let module = try parsed(wasm)
        // Output goes to files, not pipes: a pipe that fills while the program runs on this thread would block it.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-js-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let outURL = folder.appendingPathComponent("out"), errURL = folder.appendingPathComponent("err")
        FileManager.default.createFile(atPath: outURL.path, contents: nil)
        FileManager.default.createFile(atPath: errURL.path, contents: nil)
        let stdin = open("/dev/null", O_RDONLY), stdout = open(outURL.path, O_WRONLY), stderr = open(errURL.path, O_WRONLY)
        defer { close(stdin); close(stdout); close(stderr) }

        let engine = Engine(configuration: EngineConfiguration(epochInterruption: true))
        let store = Store(engine: engine)
        store.setEpochDeadline(ticksBeyondCurrent: 1)
        // No preopens: the program sees no folder at all. Its arguments are the only way in.
        let bridge = try WASIBridgeToHost(args: ["qjs", "--memory-limit", memoryLimit, "-e", code], environment: [:],
                                          preopens: [], stdin: stdin, stdout: stdout, stderr: stderr)
        let ticker = engine.epochTicker
        let timer = DispatchWorkItem { ticker.increment() }
        DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(Int(timeLimit.components.seconds)), execute: timer)
        defer { timer.cancel() }
        var exitCode: UInt32 = 0
        var timedOut = false
        try bridge.runAndClose { wasi in
            var imports = Imports()
            wasi.link(to: &imports, store: store)
            let instance = try module.instantiate(store: store, imports: imports)
            do {
                exitCode = try wasi.start(instance)
            } catch {
                // The epoch deadline turns into a trap; anything else is the program's own failure.
                if timer.isCancelled == false, "\(error)".lowercased().contains("epoch") { timedOut = true } else { throw error }
            }
        }
        if timedOut { throw Timeout() }
        func read(_ url: URL) -> String {
            let data = (try? Data(contentsOf: url)) ?? Data()
            let text = String(decoding: data.prefix(outputLimit * 4), as: UTF8.self)
            return text.count > outputLimit ? String(text.prefix(outputLimit)) + "\n… (output cut)" : text
        }
        return Result(output: read(outURL).trimmingCharacters(in: .newlines), errors: read(errURL).trimmingCharacters(in: .newlines), exitCode: exitCode)
    }
}
