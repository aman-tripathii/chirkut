import AVFoundation
import BundleTools
import CryptoKit
import Foundation
import Observation

/// Voices that are a separate download. Each runs on this Mac as its own process, without network.
///
/// - Supertonic 3 (Supertone; code MIT, model OpenRAIL-M): can laugh, sigh and breathe. Native.
/// - Mithi (Oomni, Apache-2.0): Indian voices. Needs Python, and reads text through espeak-ng
///   (GPL-3.0), which is why neither is part of the app.
@MainActor
@Observable
public final class VoicePack {
    public enum Kind: String, Sendable { case supertonic, mithi }
    public static let supertonic = VoicePack(.supertonic), mithi = VoicePack(.mithi)
    public static let all = [supertonic, mithi]
    /// The packs to offer here. Mithi installs a Python engine with Homebrew's uv: offered only
    /// where uv is present (a developer's Mac) or Mithi is already installed, never as a
    /// "run brew install uv in Terminal" dead end on a friend's Mac.
    @MainActor public static var offered: [VoicePack] { all.filter { $0.kind != .mithi || $0.isReady || uv != nil } }
    public enum State: Equatable { case missing, installing(String), ready, failed(String) }

    public let kind: Kind
    /// A chosen voice is kept as "mithi:anirban", in the same setting as a Mac voice's identifier.
    nonisolated public var prefix: String { kind.rawValue + ":" }
    nonisolated public let kindName: String
    public let voices: [String]
    public private(set) var state: State
    @ObservationIgnored public private(set) lazy var engine = VoiceEngine(self)

    nonisolated let folder: URL
    nonisolated var python: URL { folder.appendingPathComponent("venv/bin/python") }
    nonisolated var model: URL { folder.appendingPathComponent("model") }
    nonisolated private var done: URL { folder.appendingPathComponent("installed-\(source.revision)") }
    nonisolated private let source: Source

    /// Pinned, and every file checked before use (read 2026-12-08).
    struct Source: Sendable { let repo, revision: String; let files: [(path: String, sha256: String)] }
    nonisolated static let mithiSource = Source(repo: "Oomni/mithi-v2-flash", revision: "1fc0dd68496a2483508ec764d310146c41ff90be", files: [
        ("run.py", "e36d7d5381d6e5b82f99cfadf05ee1848027dbcf503c6d2ca3443769f5e429ec"),
        ("config.json", "d8fb1c38620ae5c334149fe62f82e39525ac3fbb7155d63fe6ff34a55f775f95"),
        ("decoder.safetensors", "ac23543e42b771a985dd835faff45549e798cdce6893675681f9f0a872478cf8"),
        ("voices.safetensors", "8d0fac38a44762260e2177c188328659fc06c549bd3ff1064ea978d050c6c37f"),
        ("writer.safetensors", "b64ad7c92e8bfe66797f519ad508532a6a314edb51e2c1cc08003d84ea486562"),
        ("indic_encoder/config.json", "4b750e58ef4f52e4fe7c218243af6ba0e3ebf65bb0bb2f76c316fd113a69db3e"),
        ("indic_encoder/model.safetensors", "839472b327c09e1d68d235c654e20e1ebe9d0101f41b9bc22f31fe9032f6ff9c"),
        ("indic_encoder/old2new.npy", "5aafbba764e27ff63fad04dbb5a297cc00fb01cb63b29a0efcd4a532a8d3aa54"),
        ("indic_encoder/spiece.model", "3a1173c2b6e144a02c001e289a05b5dbefddf247c50d4dcf42633158b2968fcb"),
    ])
    nonisolated static let supertonicSource = Source(repo: "Supertone/supertonic-3", revision: "3cadd1ee6394adea1bd021217a0e650ede09a323", files: [
        ("onnx/tts.json", "42078d3aef1cd43ab43021f3c54f47d2d75ceb4e75f627f118890128b06a0d09"),
        ("onnx/unicode_indexer.json", "9bf7346e43883a81f8645c81224f786d43c5b57f3641f6e7671a7d6c493cb24f"),
        ("onnx/duration_predictor.onnx", "c3eb91414d5ff8a7a239b7fe9e34e7e2bf8a8140d8375ffb14718b1c639325db"),
        ("onnx/text_encoder.onnx", "c7befd5ea8c3119769e8a6c1486c4edc6a3bc8365c67621c881bbb774b9902ff"),
        ("onnx/vector_estimator.onnx", "883ac868ea0275ef0e991524dc64f16b3c0376efd7c320af6b53f5b780d7c61c"),
        ("onnx/vocoder.onnx", "085de76dd8e8d5836d6ca66826601f615939218f90e519f70ee8a36ed2a4c4ba"),
        ("voice_styles/M1.json", "e35604687f5d23694b8e91593a93eec0e4eca6c0b02bb8ed69139ab2ea6b0a5b"),
        ("voice_styles/M2.json", "b76cbf62bac707c710cf0ae5aba5e31eea1a6339a9734bfae33ab98499534a50"),
        ("voice_styles/M3.json", "ea1ac35ccb91b0d7ecad533a2fbd0eec10c91513d8951e3b25fbba99954e159b"),
        ("voice_styles/M4.json", "ca8eefad4fcd989c9379032ff3e50738adc547eeb5e221b82593a6d7b3bac303"),
        ("voice_styles/M5.json", "dd22b92740314321f8ae11c5e87f8dd60d060f15dd3a632b5adf77f471f77af2"),
    ])

    init(_ kind: Kind) {
        self.kind = kind
        source = kind == .mithi ? Self.mithiSource : Self.supertonicSource
        kindName = kind == .mithi ? "Mithi" : "Supertonic"
        voices = kind == .mithi ? ["anirban", "satvik", "nakul", "vasant", "siddhant"] : ["M1", "M2", "M3", "M4", "M5"]
        folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Chirkut/Voices/" + (kind == .mithi ? "mithi-v2-flash" : "supertonic-3"))
        state = .missing
        if FileManager.default.fileExists(atPath: done.path) { state = .ready }
    }

    public var isReady: Bool { state == .ready }

    /// Only from a button the user pressed.
    public func install() async {
        if case .installing = state { return }
        do {
            guard parts != nil else { throw Problem("The voice helper is missing. Reinstall Chirkut.") }
            let uv = Self.uv
            if kind == .mithi, uv == nil { throw Problem("This needs uv, the Python installer. In Terminal: brew install uv. Then press Download again.") }
            state = .installing("Downloading the voice…")
            try await fetch()
            if kind == .mithi, let uv, let parts {
                state = .installing("Installing its engine (about 1 GB)…")
                if !FileManager.default.isExecutableFile(atPath: python.path) { try await Self.run(uv, ["venv", "--python", "3.12", folder.appendingPathComponent("venv").path]) }
                try await Self.run(uv, ["pip", "install", "--compile-bytecode", "--python", python.path, "-r", parts.appendingPathComponent("requirements.txt").path])
            }
            try Data().write(to: done)
            state = .ready
        } catch { state = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription) }
    }

    public func remove() {
        engine.stop()
        try? FileManager.default.removeItem(at: folder)
        state = .missing
    }

    struct Problem: LocalizedError { let errorDescription: String?; init(_ text: String) { errorDescription = text } }

    nonisolated private func fetch() async throws {
        for file in source.files {
            let target = model.appendingPathComponent(file.path)
            if (try? ModelStore.sha256(of: target)) == file.sha256 { continue }
            let (got, response) = try await URLSession.shared.download(from: URL(string: "https://huggingface.co/\(source.repo)/resolve/\(source.revision)/\(file.path)")!)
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

    /// The helper: in the app, or in the repository for a bare debug build.
    nonisolated var parts: URL? {
        let here = URL(fileURLWithPath: FileManager.default.currentDirectoryPath), helper = kind == .mithi ? "server.py" : "chirkut-voice"
        let found = [Bundle.main.resourceURL?.appendingPathComponent("voices/\(kind.rawValue)"), here.appendingPathComponent(kind == .mithi ? "packaging/voices/mithi" : ".build/supertonic/engine")]
            .compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent(helper).path) }
        // In a downloaded app the helper carries the quarantine flag and Gatekeeper may refuse to run
        // it: run it from Chirkut's own clean copy, as the model server does.
        guard let found, kind != .mithi else { return found }
        return RunnableCopy.of(found, probe: helper, name: "voice-\(kind.rawValue)",
                               version: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0")
    }

    /// What starts the helper. It gets no network: it needs none, and Microsoft's ONNX Runtime would report usage.
    nonisolated var command: [String]? {
        guard let parts else { return nil }
        return ["/usr/bin/sandbox-exec", "-p", "(version 1)(allow default)(deny network*)"]
            + (kind == .mithi ? [python.path, "-I", parts.appendingPathComponent("server.py").path, model.path] : [parts.appendingPathComponent("chirkut-voice").path, model.path])
    }

    /// Samples a second in the sound it makes.
    nonisolated var rate: Double { kind == .mithi ? 24000 : 44100 }
}

/// The helper process: started when a conversation begins, gone after five idle minutes.
/// Memory while it runs (measured 2026-12-08, M5): Supertonic 0.5 GB, Mithi 1.1 GB.
@MainActor
public final class VoiceEngine {
    private unowned let pack: VoicePack
    init(_ pack: VoicePack) { self.pack = pack }
    static let idleLimit: Duration = .seconds(300)

    private var process: Process?
    private var input: FileHandle?
    private var waiting: [String: CheckedContinuation<[Float], Error>] = [:]
    private var idle: Task<Void, Never>?
    private var run = 0

    public func warm() {
        guard pack.isReady, let command = pack.command else { return }
        touch()
        guard process?.isRunning != true else { return }
        let process = Process(), stdin = Pipe(), stdout = Pipe()
        process.executableURL = URL(fileURLWithPath: command[0])
        process.arguments = Array(command.dropFirst())
        process.environment = ["ORT_DISABLE_TELEMETRY": "1", "HF_HUB_OFFLINE": "1", "TRANSFORMERS_OFFLINE": "1", "HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"]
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
        Thread.detachNewThread { [weak self] in
            while let header = Self.line(reading), let object = try? JSONSerialization.jsonObject(with: header) as? [String: Any], let id = object["id"] as? String {
                let count = object["bytes"] as? Int ?? 0, sound = Self.bytes(reading, count), problem = object["error"] as? String
                guard sound.count == count else { break }
                let samples = sound.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
                Task { @MainActor [weak self] in self?.finish(id, problem == nil ? .success(samples) : .failure(VoicePack.Problem(problem!))) }
            }
            Task { @MainActor [weak self] in self?.ended(mine) }
        }
    }

    /// Mono, at the pack's rate.
    func speech(_ text: String, voice: String, feeling: String? = nil) async throws -> [Float] {
        warm()
        guard let input, process?.isRunning == true else { throw VoicePack.Problem("The voice is not running.") }
        let id = UUID().uuidString, hindi = text.unicodeScalars.contains { (0x0900...0x097F).contains($0.value) }
        let line = try JSONSerialization.data(withJSONObject: ["id": id, "text": pack.kind == .supertonic ? SupertonicText.prepared(text, feeling: feeling) : text, "lang": hindi ? "hi" : "en", "voice": voice, "steps": 8, "speed": SupertonicText.speed(of: text, isSerious: AssistantInstructions.isSerious)] as [String: Any]) + Data("\n".utf8)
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
    private let engine = AVAudioEngine(), node = AVAudioPlayerNode(), pitch = AVAudioUnitTimePitch()
    private var format: AVAudioFormat?

    /// `onEnd` once it has been heard. `semitones`: deeper below 0, lighter above.
    func play(_ samples: [Float], rate: Double, semitones: Float, onEnd: @escaping @MainActor () -> Void) throws {
        // In a conversation the echo-cancelling engine plays it: it can only take away what it plays.
        if DuplexAudio.shared.isRunning { return DuplexAudio.shared.play(samples, rate: rate, semitones: semitones, onEnd: onEnd) }
        guard !samples.isEmpty, let wanted = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1), let buffer = AVAudioPCMBuffer(pcmFormat: wanted, frameCapacity: AVAudioFrameCount(samples.count)) else { return onEnd() }
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        if format != wanted {
            if format == nil { engine.attach(node); engine.attach(pitch); VoiceMeter.watch(engine.mainMixerNode) } else { stop() }
            engine.connect(node, to: pitch, format: wanted)
            engine.connect(pitch, to: engine.mainMixerNode, format: wanted)
            format = wanted
        }
        pitch.pitch = semitones * 100
        pitch.bypass = semitones == 0
        // Also after headphones came or went, which stops the engine.
        if !engine.isRunning { try engine.start() }
        node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { @Sendable _ in Task { @MainActor in onEnd() } }
        node.play()
    }

    func stop() {
        DuplexAudio.shared.silence()
        if format != nil { node.stop(); engine.stop() }
    }
}

/// Text as Supertonic reads it, with a laugh, sigh or breath where the words call for one.
enum SupertonicText {
    // Cleaning adapted from supertone-inc/supertonic @ 1e9799e, swift/Sources/Helper.swift, licence MIT.
    static func prepared(_ sentence: String, feeling given: String? = nil) -> String {
        var text = sentence.decomposedStringWithCompatibilityMapping
        text = String(String.UnicodeScalarView(text.unicodeScalars.filter { !$0.properties.isEmojiPresentation && !(0x2600...0x27BF).contains($0.value) && $0.value != 0xFE0F }))
        for (old, new) in ["–": "-", "—": ", ", "‑": "-", "_": " ", "“": "\"", "”": "\"", "‘": "'", "’": "'", "`": "'", "[": " ", "]": " ", "|": " ", "/": " ", "#": " ", "<": " ", ">": " ", "*": " ", "@": " at ", "&": " and "] {
            text = text.replacingOccurrences(of: old, with: new)
        }
        text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if let last = text.last, !".!?;:,'\")।…".contains(last) { text += "." }
        return ((given ?? feeling(in: sentence)).map { "<\($0)> " } ?? "") + text
    }

    /// The same pace for everything sounds flat: quicker when excited or asking, slower when it is serious.
    static func speed(of sentence: String, isSerious: Bool) -> Double {
        if isSerious { return 0.93 }
        return sentence.contains("!") ? 1.16 : sentence.contains("?") ? 1.1 : 1.05
    }

    /// Decided by the words, not the model: small models laugh at everything.
    static func feeling(in sentence: String) -> String? {
        func has(_ pattern: String) -> Bool { sentence.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
        if has(#"\b(ha(ha)+|lol|hilarious|that('s| is) funny|made me laugh|good one|just kidding|punchline)\b|हाहा|मज़ाक|😂|🤣|😄"#) || has(#"^(yay|wow|woohoo|brilliant|amazing|congratulations|well done|arre waah|वाह|अरे वाह|बधाई)\b"#) { return "laugh" }
        if has(#"^(sorry|i am sorry|i'm sorry|unfortunately|oh no|alas|माफ़|माफ|अफ़सोस)"#) || has(#"\b(did not work|didn't work|failed again|could not do|couldn't do)\b"#) { return "sigh" }
        if has(#"^(hmm|well,|okay,|let me (see|think)|good night|goodnight|अच्छा,|शुभ रात्रि)"#) { return "breath" }
        return nil
    }
}
