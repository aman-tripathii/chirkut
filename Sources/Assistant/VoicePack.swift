import AVFoundation
import CryptoKit
import Foundation
import Observation

/// The Mithi voices (Oomni, Apache-2.0): natural Indian voices for English, Hindi and a mix of
/// both. An optional download, not part of the app: it needs Python, and reads text through
/// espeak-ng (GPL-3.0), so it lives in its own folder and runs as its own process.
@MainActor
@Observable
public final class VoicePack {
    public static let shared = VoicePack()
    public enum State: Equatable { case missing, installing(String), ready, failed(String) }

    /// The voices offered. The identifier is kept in the same setting as a Mac voice's.
    public static let prefix = "mithi:"
    public static let voices = ["anirban", "satvik", "nakul", "vasant", "siddhant"]

    public private(set) var state: State
    nonisolated static let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Chirkut/Voices/mithi-v2-flash")
    nonisolated static var python: URL { folder.appendingPathComponent("venv/bin/python") }
    nonisolated static var model: URL { folder.appendingPathComponent("model") }
    nonisolated private static var done: URL { folder.appendingPathComponent("installed-\(revision)") }

    /// Pinned: the model's own code runs here, so every file is checked before use (read 2026-12-08).
    nonisolated static let revision = "1fc0dd68496a2483508ec764d310146c41ff90be"
    nonisolated static let files: [(path: String, sha256: String)] = [
        ("run.py", "e36d7d5381d6e5b82f99cfadf05ee1848027dbcf503c6d2ca3443769f5e429ec"),
        ("config.json", "d8fb1c38620ae5c334149fe62f82e39525ac3fbb7155d63fe6ff34a55f775f95"),
        ("decoder.safetensors", "ac23543e42b771a985dd835faff45549e798cdce6893675681f9f0a872478cf8"),
        ("voices.safetensors", "8d0fac38a44762260e2177c188328659fc06c549bd3ff1064ea978d050c6c37f"),
        ("writer.safetensors", "b64ad7c92e8bfe66797f519ad508532a6a314edb51e2c1cc08003d84ea486562"),
        ("indic_encoder/config.json", "4b750e58ef4f52e4fe7c218243af6ba0e3ebf65bb0bb2f76c316fd113a69db3e"),
        ("indic_encoder/model.safetensors", "839472b327c09e1d68d235c654e20e1ebe9d0101f41b9bc22f31fe9032f6ff9c"),
        ("indic_encoder/old2new.npy", "5aafbba764e27ff63fad04dbb5a297cc00fb01cb63b29a0efcd4a532a8d3aa54"),
        ("indic_encoder/spiece.model", "3a1173c2b6e144a02c001e289a05b5dbefddf247c50d4dcf42633158b2968fcb"),
    ]

    init() { state = FileManager.default.fileExists(atPath: Self.done.path) ? .ready : .missing }

    public var isReady: Bool { state == .ready }

    /// Only from a button the user pressed.
    public func install() async {
        if case .installing = state { return }
        do {
            guard let uv = Self.uv else { throw Problem("This needs uv, the Python installer. In Terminal: brew install uv. Then press Download again.") }
            guard let parts = Self.parts else { throw Problem("The voice helper is missing. Reinstall Chirkut.") }
            state = .installing("Downloading the voice…")
            try await Self.fetch()
            state = .installing("Installing its engine (about 1 GB)…")
            if !FileManager.default.isExecutableFile(atPath: Self.python.path) { try await Self.run(uv, ["venv", "--python", "3.12", Self.folder.appendingPathComponent("venv").path]) }
            try await Self.run(uv, ["pip", "install", "--compile-bytecode", "--python", Self.python.path, "-r", parts.appendingPathComponent("requirements.txt").path])
            try Data().write(to: Self.done)
            state = .ready
        } catch { state = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription) }
    }

    public func remove() {
        VoiceEngine.shared.stop()
        try? FileManager.default.removeItem(at: Self.folder)
        state = .missing
    }

    struct Problem: LocalizedError { let errorDescription: String?; init(_ text: String) { errorDescription = text } }

    nonisolated private static func fetch() async throws {
        for file in files {
            let target = model.appendingPathComponent(file.path)
            if (try? ModelStore.sha256(of: target)) == file.sha256 { continue }
            let (got, response) = try await URLSession.shared.download(from: URL(string: "https://huggingface.co/Oomni/mithi-v2-flash/resolve/\(revision)/\(file.path)")!)
            defer { try? FileManager.default.removeItem(at: got) }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Problem("Hugging Face did not send \(file.path).") }
            guard try ModelStore.sha256(of: got) == file.sha256 else { throw Problem("\(file.path) is not the file it should be, so it was not used.") }
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: got, to: target)
        }
    }

    nonisolated private static func run(_ tool: URL, _ arguments: [String]) async throws {
        try await Task.detached {
            let process = Process(), errors = Pipe()
            process.executableURL = tool
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = errors
            try process.run()
            let text = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw Problem("Installing the voice engine failed: \(text.suffix(200))") }
        }.value
    }

    nonisolated private static var uv: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["/opt/homebrew/bin/uv", "/usr/local/bin/uv", home + "/.local/bin/uv", home + "/.cargo/bin/uv"].first(where: FileManager.default.isExecutableFile).map(URL.init(fileURLWithPath:))
    }

    /// server.py and requirements.txt: in the app, or in the repository for a bare debug build.
    nonisolated static var parts: URL? {
        [Bundle.main.resourceURL?.appendingPathComponent("voices/mithi"), URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("packaging/voices/mithi")]
            .compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("server.py").path) }
    }
}

/// The helper process: started when a conversation begins, gone after five idle minutes.
/// About 1.3 GB of memory while it runs (measured 2026-12-08, M5).
@MainActor
public final class VoiceEngine {
    public static let shared = VoiceEngine()
    static let idleLimit: Duration = .seconds(300)

    private var process: Process?
    private var input: FileHandle?
    private var waiting: [String: CheckedContinuation<[Float], Error>] = [:]
    private var idle: Task<Void, Never>?
    private var run = 0

    public func warm() {
        guard VoicePack.shared.isReady, let server = VoicePack.parts?.appendingPathComponent("server.py") else { return }
        touch()
        guard process?.isRunning != true else { return }
        let process = Process(), stdin = Pipe(), stdout = Pipe()
        process.executableURL = VoicePack.python
        process.arguments = ["-I", server.path, VoicePack.model.path]
        process.environment = ["HF_HUB_OFFLINE": "1", "TRANSFORMERS_OFFLINE": "1", "HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"]
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        // Writing to a helper that died must not end the app.
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        guard (try? process.run()) != nil else { return }
        run += 1
        let mine = run
        self.process = process
        input = stdin.fileHandleForWriting
        let reading = stdout.fileHandleForReading
        Thread.detachNewThread {
            while let header = Self.line(reading), let object = try? JSONSerialization.jsonObject(with: header) as? [String: Any], let id = object["id"] as? String {
                let count = object["bytes"] as? Int ?? 0, sound = Self.bytes(reading, count), problem = object["error"] as? String
                guard sound.count == count else { break }
                let samples = sound.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
                Task { @MainActor in Self.shared.finish(id, problem == nil ? .success(samples) : .failure(VoicePack.Problem(problem!))) }
            }
            Task { @MainActor in Self.shared.ended(mine) }
        }
    }

    /// 24 kHz mono.
    func speech(_ text: String, voice: String) async throws -> [Float] {
        warm()
        guard let input, process?.isRunning == true else { throw VoicePack.Problem("The voice is not running.") }
        let id = UUID().uuidString, hindi = text.unicodeScalars.contains { (0x0900...0x097F).contains($0.value) }
        let line = try JSONSerialization.data(withJSONObject: ["id": id, "text": text, "lang": hindi ? "hi" : "en", "voice": voice]) + Data("\n".utf8)
        return try await withCheckedThrowingContinuation { continuation in
            waiting[id] = continuation
            do { try input.write(contentsOf: line) } catch { finish(id, .failure(error)) }
        }
    }

    public func stop() {
        idle?.cancel()
        try? input?.close()
        process?.terminate()
        ended(run)
    }

    private func touch() {
        idle?.cancel()
        idle = Task { [weak self] in
            try? await Task.sleep(for: Self.idleLimit)
            if !Task.isCancelled { self?.stop() }
        }
    }

    private func finish(_ id: String, _ result: Result<[Float], Error>) { waiting.removeValue(forKey: id)?.resume(with: result) }

    private func ended(_ which: Int) {
        guard which == run else { return }
        process = nil
        input = nil
        for id in waiting.keys { finish(id, .failure(VoicePack.Problem("The voice stopped."))) }
    }

    nonisolated private static func line(_ file: FileHandle) -> Data? {
        var line = Data()
        while let byte = try? file.read(upToCount: 1), !byte.isEmpty {
            if byte[byte.startIndex] == 10 { return line }
            line += byte
        }
        return nil
    }

    nonisolated private static func bytes(_ file: FileHandle, _ count: Int) -> Data {
        var data = Data()
        while data.count < count, let more = try? file.read(upToCount: count - data.count), !more.isEmpty { data += more }
        return data
    }
}

/// Plays the helper's sentences one after another.
@MainActor
final class SpeechPlayer {
    private let engine = AVAudioEngine(), node = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 24000, channels: 1)!
    private var isSetUp = false

    /// `onEnd` once it has been heard.
    func play(_ samples: [Float], onEnd: @escaping @MainActor () -> Void) throws {
        guard !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return onEnd() }
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        if !isSetUp { engine.attach(node); engine.connect(node, to: engine.mainMixerNode, format: format); isSetUp = true }
        // Also after headphones came or went, which stops the engine.
        if !engine.isRunning { try engine.start() }
        node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { @Sendable _ in Task { @MainActor in onEnd() } }
        node.play()
    }

    func stop() { if isSetUp { node.stop(); engine.stop() } }
}
