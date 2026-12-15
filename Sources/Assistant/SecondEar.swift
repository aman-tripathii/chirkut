import CEar
import Foundation
import Security

/// A second ear on the user's own sentences: a recogniser that knows the name and Hinglish
/// (Qwen3-ASR through transcribe.cpp), and a voice print that tells the user from other people
/// (CAM++ through sherpa-onnx). Everything stays on this Mac.
///
/// Measured on the user's twelve Hinglish sentences (2026-12-09): Apple's dictation wrote the
/// name "Chiku" 4 times out of 4, Qwen3-ASR "चिरकुट" 4 out of 4, at 0.13 to 0.3 s a sentence.
/// Without a Hindi hint it once wrote Arabic letters; with one, English came out in Hindi letters.
public final class SecondEar: @unchecked Sendable {
    public static let shared = SecondEar()

    /// Where the models are downloaded to.
    public static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Chirkut/Ear", isDirectory: true)
    }
    public static let recogniserFile = "Qwen3-ASR-0.6B-Q4_K_M.gguf"
    public static let voicePrintFile = "campplus_sv_zh_en_16k-common_advanced.onnx"
    /// IndicConformer 600M (AI4Bharat, MIT) for Hindi, made from the user's own download by
    /// scripts/make-indic-ear.py: a 0.9 GB model and its tokens, in this folder.
    public static let indicFolder = "indic-conformer-hi"

    /// Which recogniser listens again. Measured 2026-12-14 on 25 FLEURS Hindi and 25 MUCS Hinglish
    /// clips: IndicConformer got 10.7% of Hindi words wrong where Qwen3-ASR (full precision) got
    /// 18.2%, did better on Hinglish too, and took about a tenth of the time. But it writes
    /// everything in Hindi letters and takes no hint for the name, so Qwen3-ASR stays the default
    /// until IndicConformer is chosen.
    public enum Recogniser: String, CaseIterable, Sendable {
        case qwen, indic
        public var name: String { self == .qwen ? "Qwen3-ASR" : "IndicConformer" }
        var files: [String] {
            self == .qwen ? [SecondEar.recogniserFile] : ["\(SecondEar.indicFolder)/model.int8.onnx", "\(SecondEar.indicFolder)/tokens.txt"]
        }
        var isInstalled: Bool { files.allSatisfy { FileManager.default.fileExists(atPath: SecondEar.folder.appendingPathComponent($0).path) } }
    }
    public static let recogniserKey = "voice.recogniser"
    /// The chosen recogniser when it is installed, else the first installed one (Qwen3-ASR first).
    public static func choose(_ chosen: Recogniser?, installed: [Recogniser]) -> Recogniser? {
        if let chosen, installed.contains(chosen) { return chosen }
        return Recogniser.allCases.first(where: installed.contains)
    }
    public static var installedRecognisers: [Recogniser] { libraries == nil ? [] : Recogniser.allCases.filter(\.isInstalled) }
    public static var recogniser: Recogniser? {
        choose(UserDefaults.standard.string(forKey: recogniserKey).flatMap(Recogniser.init(rawValue:)), installed: installedRecognisers)
    }

    /// The libraries, in the app (Contents/Frameworks/Ear), or CHIRKUT_EAR_LIBS in development.
    static var libraries: URL? {
        if let dev = ProcessInfo.processInfo.environment["CHIRKUT_EAR_LIBS"] { return URL(fileURLWithPath: dev) }
        guard let frameworks = Bundle.main.privateFrameworksURL?.appendingPathComponent("Ear") else { return nil }
        return FileManager.default.fileExists(atPath: frameworks.path) ? frameworks : nil
    }

    public static var hasRecogniser: Bool { recogniser != nil }
    public static var hasVoicePrint: Bool { libraries != nil && FileManager.default.fileExists(atPath: folder.appendingPathComponent(voicePrintFile).path) }

    /// One call at a time: neither engine computes two things at once.
    private let queue = DispatchQueue(label: "app.chirkut.second-ear", qos: .userInitiated)
    /// The recogniser in memory, if any: only one at a time, each holds several hundred MB.
    private var loaded: Recogniser?
    private var printLoaded = false
    /// Why an engine would not load, for the log and Settings; nil once it works.
    public private(set) var problem: String?
    private var idle: DispatchWorkItem?
    /// The recogniser is unloaded after this long unused: it holds several hundred MB.
    static let idleSeconds = 300.0

    /// What was said, in the recogniser's own script (Devanagari for Hindi); nil when it is not
    /// installed or fails. `using` names a recogniser instead of the chosen one (tests).
    public func transcribe(_ samples: [Float], words: [String] = ["Chirkut"], using: Recogniser? = nil) async -> String? {
        guard let wanted = using ?? Self.recogniser, Self.installedRecognisers.contains(wanted),
              samples.count > 8000, let libraries = Self.libraries else { return nil }
        return await withCheckedContinuation { done in
            queue.async {
                done.resume(returning: self.run(samples, words: words, wanted: wanted, libraries: libraries))
            }
        }
    }

    /// Dictation heard English, and the second recogniser wrote it in Hindi letters ("ये चिरकुट गो
    /// लेफ्ट"): dictation's words are better then, and only they work for orders like "go left".
    /// English means fewer than two common Hindi words among dictation's words. The list leaves out
    /// Hindi words that are also English ("do", "to", "main", "sun"): "what do you see on my
    /// screen" and "scroll to top" each counted as Hindi and went to the model in Devanagari
    /// (2026-12-14 and 15). One Hindi word is not enough either ("open settings yaar").
    public static func prefersDictation(_ dictation: String, over second: String) -> Bool {
        guard second.unicodeScalars.contains(where: { (0x0900...0x097F).contains($0.value) }) else { return false }
        let words = dictation.lowercased().split { !$0.isLetter }.map(String.init)
        return words.count >= 2 && words.filter(hindiWords.contains).count < 2
    }

    static let hindiWords: Set<String> = ["hai", "hain", "hoon", "hu", "tha", "thi", "kya", "kaisa", "kaise", "kaun", "kab", "kahan", "kyun", "ka", "ki", "ke", "ko", "se", "mein", "mera", "meri", "tera", "teri", "tu", "tum", "aap", "yaar", "bhai", "nahi", "nahin", "haan", "acha", "achha", "theek", "kar", "karo", "karna", "aaj", "kal", "abhi", "bhi", "toh", "aur", "bata", "chal", "wala", "wali", "hua", "hoga", "raha", "rahi", "rahe", "gaya", "kiya", "kara", "diya"]

    /// Every letter is Latin or Devanagari: what the user speaks, in either way of writing.
    public static func isUsable(_ text: String) -> Bool {
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        return !letters.isEmpty && letters.allSatisfy { $0.isASCII || (0x00C0...0x024F).contains($0.value) || (0x0900...0x097F).contains($0.value) }
    }

    private func run(_ samples: [Float], words: [String], wanted: Recogniser, libraries: URL) -> String? {
        idle?.cancel()
        if loaded != wanted {
            unloadRecogniser()
            var error = [CChar](repeating: 0, count: 512)
            let status: Int32
            switch wanted {
            case .qwen:
                status = ear_asr_load(libraries.appendingPathComponent("transcribe").path, Self.folder.appendingPathComponent(Self.recogniserFile).path, &error, Int32(error.count))
            case .indic:
                let dir = Self.folder.appendingPathComponent(Self.indicFolder)
                status = ear_ctc_load(libraries.appendingPathComponent("sherpa").path, dir.appendingPathComponent("model.int8.onnx").path, dir.appendingPathComponent("tokens.txt").path, &error, Int32(error.count))
            }
            guard status == 0 else { problem = "\(wanted.name): " + String(cString: error); return nil }
            loaded = wanted
            problem = nil
            loadedAt = Date()
            onLog?("\(wanted.name) loaded; app memory \(Self.megabytes(Self.appMemory()))")
        }
        defer {
            scheduleUnload()
            // The first sentence after loading: memory with the recogniser at work, its peak.
            // warm() sends silence; that is not a sentence.
            if let began = loadedAt, samples.contains(where: { $0 != 0 }) { loadedAt = nil; onLog?("\(wanted.name) after its first sentence; app memory \(Self.megabytes(Self.appMemory())) (loaded \(Int(Date().timeIntervalSince(began))) s ago)") }
        }
        var out = [CChar](repeating: 0, count: 4096)
        if wanted == .indic {
            // One pass: it writes Hindi letters only and takes no hint for the name.
            let written = samples.withUnsafeBufferPointer { ear_ctc_run($0.baseAddress, Int32($0.count), &out, Int32(out.count)) }
            guard written >= 0 else { return nil }
            let text = String(cString: out).trimmingCharacters(in: .whitespacesAndNewlines)
            return Self.isUsable(text) ? text : nil
        }
        let pointers = words.map { strdup($0) }
        defer { pointers.forEach { free($0) } }
        // No language first: with a Hindi hint, English came out in Hindi letters. The hint only
        // when the model wandered into another script (Arabic, twice in twelve Hinglish sentences).
        for language in [nil, "hi"] as [String?] {
            let written = pointers.map { UnsafePointer($0) }.withUnsafeBufferPointer { list in
                samples.withUnsafeBufferPointer { pcm in
                    ear_asr_run(pcm.baseAddress, Int32(pcm.count), language, list.baseAddress, Int32(list.count), &out, Int32(out.count))
                }
            }
            guard written >= 0 else { return nil }
            let text = String(cString: out).trimmingCharacters(in: .whitespacesAndNewlines)
            if Self.isUsable(text) { return text }
        }
        return nil
    }

    /// Told when a recogniser loads or unloads, with the app's memory then, for the conversation log.
    /// Called on the recogniser's queue.
    public var onLog: (@Sendable (String) -> Void)?
    private var loadedAt: Date?

    /// Memory this app holds now: the larger of what macOS charges it and what it has resident
    /// (a mapped model file counts in the second only).
    public static func appMemory() -> Int64? {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        guard status == 0 else { return nil }
        return Int64(max(info.ri_phys_footprint, info.ri_resident_size))
    }

    static func megabytes(_ bytes: Int64?) -> String { bytes.map { "\($0 / 1_048_576) MB" } ?? "unknown" }

    /// On the queue.
    private func unloadRecogniser() {
        if let loaded { onLog?("\(loaded.name) unloading; app memory \(Self.megabytes(Self.appMemory()))") }
        switch loaded {
        case .qwen: ear_asr_unload()
        case .indic: ear_ctc_unload()
        case nil: break
        }
        loaded = nil
    }

    private func scheduleUnload() {
        let work = DispatchWorkItem { [weak self] in self?.unloadRecogniser() }
        idle = work
        queue.asyncAfter(deadline: .now() + Self.idleSeconds, execute: work)
    }

    /// Loads the recogniser ahead of the first sentence (a conversation began).
    public func warm() async { _ = await transcribe([Float](repeating: 0, count: 16000)) }

    /// Unloads both engines before the app quits: the graphics library aborts the process at exit
    /// while a model is still loaded (seen 2026-12-09).
    public func shutdown() {
        queue.sync {
            idle?.cancel()
            unloadRecogniser()
            if printLoaded { ear_print_unload(); printLoaded = false }
        }
    }

    /// The voice print of a stretch of speech; nil when it is not installed or too short.
    public func voicePrint(_ samples: [Float]) async -> [Float]? {
        guard Self.hasVoicePrint, samples.count >= 16000, let libraries = Self.libraries else { return nil }
        return await withCheckedContinuation { done in
            queue.async {
                if !self.printLoaded {
                    var error = [CChar](repeating: 0, count: 512)
                    let lib = libraries.appendingPathComponent("sherpa").path, model = Self.folder.appendingPathComponent(Self.voicePrintFile).path
                    guard ear_print_load(lib, model, &error, Int32(error.count)) == 0 else { self.problem = String(cString: error); return done.resume(returning: nil) }
                    self.printLoaded = true
                    self.problem = nil
                }
                var out = [Float](repeating: 0, count: 1024)
                let dim = samples.withUnsafeBufferPointer { ear_print_embed($0.baseAddress, Int32($0.count), &out, Int32(out.count)) }
                done.resume(returning: dim > 0 ? Array(out.prefix(Int(dim))) : nil)
            }
        }
    }
}

/// The user's voice, learned from a few sentences, and whether a new sentence is theirs.
///
/// A voice print is biometric: it is kept in the Keychain, on this Mac only, and Forget deletes it.
public struct VoiceProfile: Codable, Equatable, Sendable {
    public var prints: [[Float]]

    /// Starting points from the research (2026-12-09): practice uses 0.33 to 0.6 cosine for this
    /// kind of model; tuned on the user's own voice and other voices once enrolled.
    public static let accept: Float = 0.5
    public static let reject: Float = 0.3
    /// Below this much speech a print says little (errors rise steeply under 1.5 s).
    public static let shortest = 1.5

    public enum Verdict: Equatable, Sendable { case user, someoneElse, unsure }

    public init(prints: [[Float]]) { self.prints = prints.map(Self.normalised) }

    /// The average of the user's prints, at unit length.
    public var centre: [Float] {
        guard let first = prints.first else { return [] }
        var sum = [Float](repeating: 0, count: first.count)
        for print in prints where print.count == sum.count { for i in sum.indices { sum[i] += print[i] } }
        return Self.normalised(sum)
    }

    public func score(_ print: [Float]) -> Float { Self.cosine(centre, Self.normalised(print)) }

    public func verdict(_ print: [Float]?, seconds: Double) -> Verdict {
        guard let print, seconds >= Self.shortest, !prints.isEmpty else { return .unsure }
        let score = score(print)
        return score >= Self.accept ? .user : score < Self.reject ? .someoneElse : .unsure
    }

    public static func normalised(_ v: [Float]) -> [Float] {
        let length = v.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return length > 0 ? v.map { $0 / length } : v
    }

    static func cosine(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        return zip(a, b).reduce(0) { $0 + $1.0 * $1.1 }
    }

    // MARK: Keeping it

    static let account = "voice-profile"
    static let keychain = KeychainStore(service: "app.chirkut.voice-profile")
    /// Local builds have no developer team, so macOS treats every new build as a new app and asks
    /// for the Keychain password at each launch (2026-12-09). They keep the print in a file only
    /// this user can read; a Developer ID build keeps it in the Keychain.
    static let file = SecondEar.folder.appendingPathComponent("voice-profile.json")
    /// Off until the Developer ID build: tester builds (Apple Development) have a team too, and the
    /// Keychain asked for the password after updates (the review of 2026-12-11). Until then every
    /// build keeps the print in the file only this user can read. See docs/DEVELOPER-ID.md.
    static let usesKeychain = false
    static let hasTeam: Bool = {
        var code: SecCode?, info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code, let staticCode = { var s: SecStaticCode?; return SecCodeCopyStaticCode(code, [], &s) == errSecSuccess ? s : nil }(),
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let team = (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String else { return false }
        return !team.isEmpty
    }()

    public static func load() -> VoiceProfile? {
        if usesKeychain { return decode(keychain.read(account).flatMap { Data(base64Encoded: $0) }) }
        if let profile = decode(try? Data(contentsOf: file)) { return profile }
        // Kept in the Keychain by an earlier build: moved to the file once.
        guard keychain.contains(account), let moved = decode(keychain.read(account).flatMap { Data(base64Encoded: $0) }) else { return nil }
        if (try? moved.save()) != nil { try? keychain.delete(account) }
        return moved
    }

    private static func decode(_ data: Data?) -> VoiceProfile? { data.flatMap { try? JSONDecoder().decode(VoiceProfile.self, from: $0) } }

    public func save() throws {
        let data = try JSONEncoder().encode(self)
        if Self.usesKeychain { return try Self.keychain.save(data.base64EncodedString(), for: Self.account) }
        try FileManager.default.createDirectory(at: SecondEar.folder, withIntermediateDirectories: true)
        try data.write(to: Self.file, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path)
    }

    public static func forget() {
        try? keychain.delete(account)
        try? FileManager.default.removeItem(at: file)
    }
}
