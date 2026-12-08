import AVFoundation
import CoreAudio
import Foundation
import Speech

// "Hey Chirkut" without a key. Everything stays on this Mac and nothing is saved: macOS's own
// dictation engine turns sound into text, and text without the wake words is thrown away.
//
// Measured with test voices (2026-12-08, en_IN): no Apple engine knows the word. Dictation hears
// "Chirkut", "Chiraku", "Chiku" or "Chaka", depending on the voice. So there is a small built-in
// family, and the user can teach it what it hears from them.

/// Finds the wake words in what was heard.
public struct WakeMatcher: Equatable, Sendable {
    public static let learnedKey = "voice.wakePhrases"
    private static let greeting = "(?:hey|he|hi|hai|hay|ey|ei|eh|aye|ye|yeh|arre|are|ok|okay|play|हे|अरे)"
    private static let name = "(?:ch[aeiou]{1,2}r?[aeiou]?\\s?k[kaeiou]{1,3}(?:ta?|d)?|ch(?:i|ee)[rl]\\s?[ck](?:u|oo)t|shortcut|jerku|चिरकुट|चिरकूट)"

    public var learned: [String]
    public init(learned: [String] = []) { self.learned = learned }

    /// The words after the last wake words ("" when nothing follows yet); nil without them.
    public func command(in heard: String) -> String? {
        let text = Self.plain(heard)
        // "hey jaga" was taught: "he jaga" counts too.
        let own = learned.map { phrase in
            let words = phrase.split(separator: " ", maxSplits: 1).map(String.init)
            guard words.count == 2, words[0].range(of: "^\(Self.greeting)$", options: .regularExpression) != nil else { return NSRegularExpression.escapedPattern(for: phrase) }
            return Self.greeting + "\\s" + NSRegularExpression.escapedPattern(for: words[1])
        }.joined(separator: "|")
        let pattern = "(?:^|\\s)(?:\(Self.greeting)\\s\(Self.name)\(own.isEmpty ? "" : "|" + own))(?=\\s|$)"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let last = regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).last, let range = Range(last.range, in: text) else { return nil }
        return text[range.upperBound...].trimmingCharacters(in: .whitespaces)
    }

    /// The name was misheard ("he akka go sit on the left"): what follows a greeting and one or two
    /// words, at the start. Only a guess, so only for harmless orders.
    public static func guesses(in heard: String) -> [String] {
        let words = plain(heard).split(separator: " ").map(String.init)
        guard let first = words.first, first.range(of: "^(?:\(greeting)|a)$", options: .regularExpression) != nil else { return [] }
        return [2, 3].filter { words.count > $0 }.map { words.dropFirst($0).joined(separator: " ") }
    }

    /// True when what was heard is Chirkut's own answer coming back through the microphone: most
    /// of its words are words it just said ("music stopped" after "Music stopped.").
    public static func isEcho(_ heard: String, of spoken: String) -> Bool {
        // Little words are in every sentence: "and what is the capital of Japan" is no echo of "The capital of France is Paris, and…".
        if spoken.unicodeScalars.contains(where: { (0x900...0x97F).contains($0.value) }), heard.allSatisfy(\.isASCII) {
            // It speaks in Hindi letters and the recogniser writes Latin ones. Short words ("ek",
            // "tha") sound like too many others, so only the longer ones count, and three at least.
            let words = sounds(heard), said = Set(sounds(spoken))
            return words.count >= 3 && Double(words.filter(said.contains).count) / Double(words.count) >= 0.6
        }
        let little: Set<String> = ["the", "a", "an", "of", "is", "are", "was", "it", "its", "it's", "and", "to", "in", "on", "at", "for", "what", "which", "you", "your", "i", "me", "my", "that", "this", "do", "can", "with"]
        func stems(_ text: String) -> [String] {
            let all = plain(text).split(separator: " ").map(String.init), main = all.filter { !little.contains($0) }
            return (main.isEmpty ? all : main).map { String($0.prefix(4)) }
        }
        let words = stems(heard), said = Set(plain(spoken).split(separator: " ").map { String($0.prefix(4)) })
        guard !words.isEmpty, !said.isEmpty else { return false }
        return Double(words.filter(said.contains).count) / Double(words.count) >= 0.6
    }

    /// The consonants of each word that has two or more, the same for "jisne" and "जिसने".
    private static func sounds(_ text: String) -> [String] {
        let latin = text.applyingTransform(.toLatin, reverse: false)?.applyingTransform(.stripDiacritics, reverse: false) ?? text
        let same: [Character: Character] = ["m": "n", "w": "v", "z": "j", "f": "p", "q": "k"]
        return plain(latin).split(separator: " ").compactMap { word in
            var out = ""
            for letter in word where letter.isLetter && !"aeiouh".contains(letter) {
                let sound = same[letter] ?? letter
                if out.last != sound { out.append(sound) }
            }
            return out.count > 1 ? out : nil
        }
    }

    /// Stops on "the", "my" or "and": there is no order yet, so it must not be guessed at.
    public static func isHalf(_ heard: String) -> Bool {
        ["the", "a", "an", "my", "your", "and", "or", "aur", "mera", "meri", "और", "मेरा", "मेरी"].contains(plain(heard).split(separator: " ").last.map(String.init) ?? "")
    }

    /// True when the sentence stops on a word that needs another ("scroll up to the"): the speaker
    /// is thinking, not finished.
    public static func isUnfinished(_ heard: String) -> Bool {
        let open: Set<String> = ["the", "a", "an", "to", "of", "and", "or", "but", "my", "your", "with", "for", "from", "in", "on", "at", "is", "are", "if", "because", "about", "like", "um", "uh",
                                 "aur", "ki", "ka", "ke", "ko", "se", "mein", "par", "lekin", "kyunki", "और", "कि", "का", "की", "के", "को", "से", "में", "पर", "लेकिन"]
        let words = plain(heard).split(separator: " ").map(String.init)
        // "what is that for" and "turn it on" are complete; a question or a verb earlier tells.
        guard words.count > 1, let last = words.last, open.contains(last) else { return false }
        if ["on", "in"].contains(last), words.contains(where: ["turn", "switch", "log", "sign", "zoom", "what", "which", "put", "chalu"].contains) { return false }
        if ["for", "about", "like", "from", "with", "to", "at"].contains(last), ["what", "who", "where", "which", "whom"].contains(words[0]) { return false }
        return true
    }

    /// A taught phrase, or nil when it is too short or too ordinary to wake on.
    public static func teachable(_ heard: String) -> String? {
        let text = plain(heard), words = text.split(separator: " ")
        guard (2...4).contains(words.count), text.count >= 7, !["hey siri", "hey google", "hey there", "hey you", "hey what", "hey guys"].contains(text) else { return nil }
        return text
    }

    static func plain(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: #"[.,!?।]+(\s|$)"#, with: " ", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// Lets sound through only while someone may be speaking, with half a second from before it, so a
/// quiet room costs next to nothing. Used from one thread at a time.
struct SpeechGate {
    enum Event: Equatable { case none, pause }
    static let chunk = 0.1
    private var floor: Float = 0.002
    private var quiet = 0.0, open = false, length = 0.0

    var isOpen: Bool { open }

    /// `level`: the chunk's loudness (RMS, 0 to 1). `pause` comes once after 1.2 s of quiet, or
    /// after 20 s without any, so the text being held never grows without end.
    mutating func hear(_ level: Float, seconds: Double) -> Event {
        let loud = level > max(floor * 2.5, 0.0035)
        // The room's own noise: falls at once, rises slowly.
        floor = level < floor ? max(level, 0.0005) : floor + (min(level, 0.05) - floor) * Float(min(seconds * (open ? 0.02 : 0.15), 1))
        if loud { open = true; quiet = 0 } else { quiet += seconds }
        guard open else { return .none }
        length += seconds
        guard quiet >= 1.2 || length >= 20 else { return .none }
        open = quiet < 1.2
        quiet = 0; length = 0
        return .pause
    }
}

@MainActor
public final class WakeListener {
    public enum Event: Equatable { case heard(String), pause(String) }

    public private(set) var isRunning = false
    /// What is being said now, and the whole phrase once the speaker pauses.
    public var onEvent: ((Event) -> Void)?
    /// The microphone changed or went away while listening.
    public var onInterrupted: (() -> Void)?

    /// How loud it is, 0 to 1, ten times a second. Only while someone looks at it.
    public var onLevel: (@MainActor (Float) -> Void)?

    private var microphone: WakeMicrophone?
    /// The microphone cannot hear what Chirkut says: Bluetooth headphones.
    public var isEchoFree: Bool { SoundOutput.isHeadphones }
    private var analyzer: SpeechAnalyzer?
    private var ear: WakeEar?
    private var results: Task<Void, Never>?
    private var still: Task<Void, Never>?
    /// Counts starts and stops, so a start that was overtaken while loading gives up.
    private var turn = 0
    /// Seconds of sound given to the recogniser, and up to where it has been dealt with.
    private var given = 0.0, done = 0.0
    private var text = VoiceTranscript()
    /// Closing a phrase makes the recogniser send it once more: not to be heard as new.
    private var isForgetting = false

    public init() {}

    private static func transcriber() async throws -> DictationTranscriber {
        let wanted = VoiceInput.preferredLocale
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: wanted) else { throw VoiceError.unsupportedLanguage(VoiceInput.displayName(wanted)) }
        return DictationTranscriber(locale: locale, contentHints: [.shortForm], transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
    }

    /// Only from a button the user pressed: the system fetches the dictation model from Apple.
    public static func downloadModel() async throws {
        try await AssetInventory.assetInstallationRequest(supporting: [try await transcriber()])?.downloadAndInstall()
    }

    public func start() async throws {
        guard !isRunning else { return }
        isRunning = true
        turn += 1
        let mine = turn
        do {
            try await VoiceInput.requestMicrophone()
            guard turn == mine else { return }
            let ear = try await listen()
            guard turn == mine else { return }
            let microphone = try WakeMicrophone(ear: ear) { [weak self] in Task { @MainActor in if self?.turn == mine { self?.onInterrupted?() } } }
            self.microphone = microphone
            microphone.start()
        } catch {
            guard turn == mine else { return }
            stop()
            throw error
        }
    }

    /// Everything but the microphone, so a test can play a file into it.
    func listen() async throws -> WakeEar {
        let mine = turn
        let transcriber = try await Self.transcriber()
        guard try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) == nil else { throw VoiceError.needsModel(VoiceInput.displayName(VoiceInput.preferredLocale)) }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw VoiceError.noMicrophone }
        let analyzer = SpeechAnalyzer(modules: [transcriber]), context = AnalysisContext()
        context.contextualStrings[.general] = ["Hey Chirkut", "Chirkut"]
        try await analyzer.setContext(context)
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(100))
        let ear = WakeEar(output: format, continuation: continuation) { [weak self] level, pause, given in
            Task { @MainActor in
                guard let self, self.turn == mine else { return }
                self.given = max(self.given, given)
                self.onLevel?(level)
                if pause { await self.paused() }
            }
        }
        try await analyzer.start(inputSequence: stream)
        guard turn == mine else { await analyzer.cancelAndFinishNow(); return ear }
        self.analyzer = analyzer
        self.ear = ear
        results = Task { @MainActor [weak self] in
            do {
                for try await result in transcriber.results {
                    guard let self, self.turn == mine, !self.isForgetting else { continue }
                    // The engine sometimes closes a phrase halfway ("Hey Chirkut" | "come here"): keep
                    // it. A closed phrase with nothing pending is the echo of our own pause.
                    if result.isFinal, self.text.pending.isEmpty { continue }
                    // A late correction of what was already acted on must not count as said again.
                    if result.range.end.seconds <= self.done + 0.05 { continue }
                    let before = self.text.text
                    self.text.apply(String(result.text.characters), isFinal: result.isFinal)
                    let heard = self.text.text
                    guard heard != before else { continue }
                    self.onEvent?(.heard(heard))
                    self.waitForStillness()
                }
            } catch { if let self, self.turn == mine { self.onInterrupted?() } }
        }
        return ear
    }

    /// With music or a fan on, the sound never pauses; the words do.
    private func waitForStillness() {
        still?.cancel()
        still = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.8))
            if !Task.isCancelled { await self?.paused() }
        }
    }

    /// Drops what was heard so far (Chirkut's own voice, for one).
    ///
    /// The recogniser's phrase is closed too, as voice agents do when the assistant stops talking
    /// (LiveKit's clear_user_turn). Only hiding it brought Chirkut's last words back in front of the
    /// user's, and the whole phrase was then taken for an echo.
    public func forget() async {
        still?.cancel()
        still = nil
        text = VoiceTranscript()
        done = given
        isForgetting = true
        try? await analyzer?.finalize(through: nil)
        isForgetting = false
        done = given
        text = VoiceTranscript()
    }

    private func paused() async {
        guard !isForgetting else { return }
        still?.cancel()
        still = nil
        let said = text.text
        done = given
        text = VoiceTranscript()
        if !said.isEmpty { onEvent?(.pause(said)) }
        // This engine never ends a phrase by itself; without this the text would grow for ever.
        try? await analyzer?.finalize(through: nil)
        text = VoiceTranscript()
    }

    public func stop() {
        isRunning = false
        turn += 1
        still?.cancel()
        still = nil
        given = 0
        done = 0
        microphone?.stop()
        microphone = nil
        ear?.finish()
        ear = nil
        results?.cancel()
        results = nil
        text = VoiceTranscript()
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
        analyzer = nil
    }
}

/// The Mac's own microphone, always: opening a Bluetooth headset's would turn its music to phone
/// quality. A capture session, not AVAudioEngine: choosing a device on the engine makes it report a
/// changed configuration and stop, every time it starts (seen 2026-12-08, macOS 27.3).
final class WakeMicrophone: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "app.chirkut.wake-microphone")
    private let ear: WakeEar
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    private var samples: [Float] = []
    private var observers: [NSObjectProtocol] = []

    init(ear: WakeEar, onLost: @escaping @Sendable () -> Void) throws {
        self.ear = ear
        super.init()
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified).devices
        guard let device = found.first(where: { $0.transportType == Int32(bitPattern: kAudioDeviceTransportTypeBuiltIn) }) else { throw VoiceError.noMicrophone }
        let input = try AVCaptureDeviceInput(device: device), output = AVCaptureAudioDataOutput()
        output.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddInput(input), session.canAddOutput(output) else { throw VoiceError.noMicrophone }
        session.addInput(input)
        session.addOutput(output)
        observers = [(AVCaptureSession.runtimeErrorNotification, session as AnyObject), (AVCaptureDevice.wasDisconnectedNotification, device as AnyObject)].map { name, object in
            NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { _ in onLost() }
        }
    }

    // Starting and stopping block, so never on the main thread.
    func start() { queue.async { self.session.startRunning() } }
    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        queue.async { self.session.stopRunning() }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        try? sampleBuffer.withAudioBufferList { list, _ in
            for buffer in list { samples += UnsafeBufferPointer<Float>(buffer) }
        }
        let size = Int(format.sampleRate * SpeechGate.chunk)
        while samples.count >= size {
            guard let chunk = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(size)) else { return }
            chunk.frameLength = AVAudioFrameCount(size)
            samples.withUnsafeBufferPointer { chunk.floatChannelData![0].update(from: $0.baseAddress!, count: size) }
            samples.removeFirst(size)
            ear.hear(chunk)
        }
    }
}

/// Where sound comes out.
enum SoundOutput {
    /// Not the Mac's own speakers, so most likely headphones: the microphone cannot hear what plays.
    /// macOS's voice processing would cancel the speakers, but inside the app it fails and gives
    /// silence ("failed to run downlink DSP", macOS 27.3, 2026-12-08), so it is not used.
    static var isHeadphones: Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return false }
        address.mSelector = kAudioDevicePropertyTransportType
        var transport: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &transport) == noErr && [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(transport)
    }
}

/// Microphone buffers to the analyzer's format, through the gate. Runs on the microphone's queue.
final class WakeEar: @unchecked Sendable {
    private let output: AVAudioFormat
    private let continuation: AsyncStream<AnalyzerInput>.Continuation
    private let onSound: @Sendable (_ level: Float, _ pause: Bool, _ given: Double) -> Void
    private var converter: AVAudioConverter?
    private var gate = SpeechGate()
    private var before: [AVAudioPCMBuffer] = []
    private var given = 0.0


    init(output: AVAudioFormat, continuation: AsyncStream<AnalyzerInput>.Continuation, onSound: @escaping @Sendable (Float, Bool, Double) -> Void) {
        self.output = output; self.continuation = continuation; self.onSound = onSound
    }

    func finish() { continuation.finish() }

    func hear(_ buffer: AVAudioPCMBuffer) {
        guard let sound = convert(buffer), sound.frameLength > 0 else { return }
        let level = Self.level(sound), event = gate.hear(level, seconds: Double(sound.frameLength) / output.sampleRate)
        if gate.isOpen || event == .pause {
            for ready in before + [sound] {
                continuation.yield(AnalyzerInput(buffer: ready))
                given += Double(ready.frameLength) / output.sampleRate
            }
            before = []
        } else {
            before = (before + [sound]).suffix(5)
        }
        // Nothing to tell in a quiet room.
        if gate.isOpen || event == .pause { onSound(event == .pause ? 0 : level, event == .pause, given) }
    }

    private func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if converter == nil || converter?.inputFormat != buffer.format { converter = AVAudioConverter(from: buffer.format, to: output) }
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * output.sampleRate / buffer.format.sampleRate) + 512
        guard let converter, let converted = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return nil }
        var supplied = false, error: NSError?
        converter.convert(to: converted, error: &error) { _, status in
            status.pointee = supplied ? .noDataNow : .haveData
            defer { supplied = true }
            return supplied ? nil : buffer
        }
        return error == nil ? converted : nil
    }

    static func level(_ buffer: AVAudioPCMBuffer) -> Float {
        let count = Int(buffer.frameLength)
        var sum: Float = 0
        if let samples = buffer.int16ChannelData?[0] { for i in 0..<count { let v = Float(samples[i]) / 32768; sum += v * v } }
        else if let samples = buffer.floatChannelData?[0] { for i in 0..<count { sum += samples[i] * samples[i] } }
        return count == 0 ? 0 : (sum / Float(count)).squareRoot()
    }
}
