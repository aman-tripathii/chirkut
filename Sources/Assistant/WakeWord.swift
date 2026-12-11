import AppKit
import AVFoundation
import CoreAudio
import Foundation
import Speech
import Synchronization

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
    /// Its name as dictation writes it when said alone: "Chiku" was 2 of 6 in a test (2026-12-09).
    static let ownName = "^(?:ch(?:i|ee)r\\s?k(?:u|oo)t|chi?ku|chikoo|चिरकुट|चिरकूट|चीकू)$"
    public init(learned: [String] = []) { self.learned = learned }

    /// The words after the last wake words ("" when nothing follows yet); nil without them.
    public func command(in heard: String) -> String? {
        let text = Self.plain(heard)
        // Its real name alone, with nothing after it: dictation sometimes drops the "hey". Only the
        // whole phrase, so "Chirkut is an app" stays talk about it.
        if text.range(of: Self.ownName, options: .regularExpression) != nil { return "" }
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

    /// "Stop", "wait", "bas": the answer stops, nothing else happens.
    public static func isStop(_ text: String) -> Bool {
        text.range(of: #"^\s*(please )?(stop|stop it|stop talking|don'?t talk|do not talk|keep quiet|silence|quiet|be quiet|shut up|enough|cancel|never ?mind|wait|chup|bas|ruk|ruko|रुको|बस|चुप)( please)?[.!]?\s*$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// The conversation is over. Dictation writes "bye-bye", and "stop, bye" ends it too.
    public static func isGoodbye(_ text: String) -> Bool {
        // A short sentence that ends on "bye" ("okay take rest bye"), unless it is about the word.
        let words = plain(text).split(separator: " ")
        if (2...6).contains(words.count), ["bye", "goodbye", "bye-bye"].contains(String(words.last!)),
           !words.contains(where: { ["say", "said", "saying", "says", "how", "word", "in"].contains(String($0)) }) { return true }
        return text.range(of: #"^\s*(ok(ay)?,? )?(stop,? )?(thanks?,? |thank you,? )?((chirkut|chiku),? )?(bye|goodbye|bye[- ]bye|that'?s all|that is all|that will be all|stop listening|go to sleep now|talk to you later|alvida|bas itna hi|अलविदा)( chirkut| for now| thanks| thank you)*[.!]?\s*$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// What follows the wake words once the recogniser has rewritten them ("Hey Chico, come here"
    /// after "Hey Chirkut" was heard): one word less when the phrase began with the name alone.
    public static func afterCall(_ said: String) -> String {
        let words = said.split(separator: " ")
        let one = words.first.map { plain(String($0)).range(of: ownName, options: .regularExpression) != nil } ?? false
        return words.dropFirst(one ? 1 : 2).joined(separator: " ")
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
    var noise: Float { floor }

    /// `level`: the chunk's loudness (RMS, 0 to 1). `pause` comes once after 1.2 s of quiet, or
    /// after 20 s without any, so the text being held never grows without end.
    /// `chirkutSpeaks`: its own voice is playing, so the noise level may fall but not rise (it would
    /// learn the voice as the room and then need the user to shout over it).
    mutating func hear(_ level: Float, seconds: Double, chirkutSpeaks: Bool = false) -> Event {
        // 1.6, not 2.5: in a room with a steady hum (0.015, measured 2026-12-09) a voice across the
        // table is only about twice as loud, and 2.5 made the user lean in to be heard at all.
        let loud = level > max(floor * 1.6, 0.0035)
        // The room's own noise: falls at once, rises slowly.
        floor = level < floor ? max(level, 0.0005) : chirkutSpeaks ? floor : floor + (min(level, 0.05) - floor) * Float(min(seconds * (open ? 0.02 : 0.15), 1))
        if loud { open = true; quiet = 0 } else { quiet += seconds }
        guard open else { return .none }
        length += seconds
        guard quiet >= 1.2 || length >= 20 else { return .none }
        open = quiet < 1.2
        quiet = 0; length = 0
        return .pause
    }
}

/// Exact zeros for four seconds: the microphone is muted, or the lid is closed. Quiet is never exact.
struct SilenceWatch {
    private var silent = 0.0, told = false
    /// True once when the silence has lasted long enough.
    mutating func hear(_ level: Float, seconds: Double) -> Bool {
        guard level == 0 else { silent = 0; told = false; return false }
        silent += seconds
        guard silent >= 4, !told else { return false }
        told = true
        return true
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
    /// Why it was last interrupted, for the log.
    public private(set) var lastProblem = ""

    /// How loud it is, 0 to 1, ten times a second. Only while someone looks at it.
    public var onLevel: (@MainActor (Float) -> Void)?

    private var microphone: WakeMicrophone?
    /// The microphone cannot hear what Chirkut says: Bluetooth headphones, or the echo-cancelling
    /// engine is what it hears through (and Chirkut speaks through it).
    public var isEchoFree: Bool { SoundOutput.isHeadphones || isDuplex }
    /// Hearing through `DuplexAudio`, not the capture session.
    public private(set) var isDuplex = false
    /// The microphone has given exact silence for a while (muted, or the lid closed).
    public var onSilent: (@MainActor () -> Void)?
    /// Someone has been speaking for half a second, loud enough not to be its own voice's remains.
    public var onVoice: (@MainActor () -> Void)?

    /// Hears through the echo-cancelling engine (already started), or back through the capture session.
    public func useDuplex(_ on: Bool) {
        guard on != isDuplex else { return }
        isDuplex = on
        ear?.takesDuplex = on
        if on, let ear { DuplexAudio.shared.onSound = { [ear] in ear.hear($0, fromDuplex: true) } } else { DuplexAudio.shared.onSound = nil }
    }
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
    /// A conversation is open: all sound is heard, not only what is loud.
    public var hearsEverything = false { didSet { ear?.hearsEverything = hearsEverything } }

    public init() {}

    /// The Mac's language when its model is installed, else an installed one of the same language
    /// (SpeechLanguage), so listening never waits on a download it can do without.
    private static func transcriber() async throws -> DictationTranscriber {
        let wanted = await VoiceInput.preferredLocale
        guard await DictationTranscriber.supportedLocale(equivalentTo: wanted) != nil else { throw VoiceError.unsupportedLanguage(await VoiceInput.displayName(wanted)) }
        let choice = await SpeechLanguage.forDictation()
        guard !choice.needsDownload else { throw VoiceError.needsModel(await VoiceInput.displayName(wanted)) }
        return DictationTranscriber(locale: choice.use, contentHints: [.shortForm], transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
    }

    /// Only from a button the user pressed: both of Apple's models for the person's language.
    public static func downloadModel() async throws { try await SpeechLanguage.download() }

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
            let microphone = try WakeMicrophone(ear: ear) { [weak self] why in Task { @MainActor in if self?.turn == mine { self?.lastProblem = "microphone: " + why; self?.onInterrupted?() } } }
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
        ear.onVoice = { [weak self] in Task { @MainActor in if let self, self.turn == mine { self.onVoice?() } } }
        ear.onSilent = { [weak self] in Task { @MainActor in if let self, self.turn == mine { self.onSilent?() } } }
        try await analyzer.start(inputSequence: stream)
        guard turn == mine else { await analyzer.cancelAndFinishNow(); return ear }
        self.analyzer = analyzer
        ear.hearsEverything = hearsEverything
        ear.takesDuplex = isDuplex
        if isDuplex { DuplexAudio.shared.onSound = { [ear] in ear.hear($0, fromDuplex: true) } }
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
                    if before.isEmpty, self.textStart == nil { self.textStart = result.range.start.seconds }
                    self.text.apply(String(result.text.characters), isFinal: result.isFinal)
                    let heard = self.text.text
                    guard heard != before else { continue }
                    self.onEvent?(.heard(heard))
                    self.waitForStillness()
                }
            } catch { if let self, self.turn == mine { self.lastProblem = "recogniser: \(error)"; self.onInterrupted?() } }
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
        _ = ear?.takePhrase()
        textStart = nil
        isForgetting = true
        try? await analyzer?.finalize(through: nil)
        isForgetting = false
        done = given
        text = VoiceTranscript()
    }

    /// When the first word of the phrase being said began, on the recogniser's clock.
    private var textStart: Double?
    /// The sound of the phrase in the last `.pause` (16 kHz mono).
    public private(set) var lastPhrase: [Float] = []

    private func paused() async {
        guard !isForgetting else { return }
        still?.cancel()
        still = nil
        let said = text.text
        lastPhrase = ear?.takePhrase(from: textStart) ?? []
        textStart = nil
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

    init(ear: WakeEar, onLost: @escaping @Sendable (String) -> Void) throws {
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
            NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { note in
                onLost("\(name.rawValue) \(note.userInfo?[AVCaptureSessionErrorKey] ?? "")")
            }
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
            ear.hear(chunk, fromDuplex: false)
        }
    }
}

/// Where sound comes out.
enum SoundOutput {
    /// Not the Mac's own speakers, so most likely headphones: the microphone cannot hear what plays.
    /// macOS's voice processing would cancel the speakers, but inside the app it fails and gives
    /// silence ("failed to run downlink DSP", macOS 27.3, 2026-12-08), so it is not used.
    static var isHeadphones: Bool {
        guard isBluetoothOutput, let name = outputName else { return false }
        return isHeadphoneName(name)
    }

    /// Bluetooth speakers are no headphones: Chirkut would hear itself. Unknown names count as speakers.
    static func isHeadphoneName(_ name: String) -> Bool {
        name.range(of: #"airpods|buds|headphone|headset|earbud|earphone|beats|\bWH-|\bWF-|quietcomfort|\bQC|pixel buds|powerbeats"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static var outputName: String? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return nil }
        address.mSelector = kAudioObjectPropertyName
        var name: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }

    private static var isBluetoothOutput: Bool {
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
    /// Development: one line a second of what the microphone delivers, to CHIRKUT_TALK_LOG.
    private static let statsFile = ProcessInfo.processInfo.environment["CHIRKUT_TALK_LOG"]
    private var statsCount = 0, statsMax: Float = 0

    init(output: AVAudioFormat, continuation: AsyncStream<AnalyzerInput>.Continuation, onSound: @escaping @Sendable (Float, Bool, Double) -> Void) {
        self.output = output; self.continuation = continuation; self.onSound = onSound
    }

    func finish() { continuation.finish() }

    /// During a conversation every sound goes to the recogniser, not only what the gate lets
    /// through: a quiet word must not be lost.
    private let wide = Mutex(false)
    var hearsEverything: Bool {
        get { wide.withLock { $0 } }
        set { wide.withLock { $0 = newValue } }
    }

    /// Which microphone path is heard; the other one's buffers are dropped.
    private let duplex = Mutex(false)
    var takesDuplex: Bool {
        get { duplex.withLock { $0 } }
        set { duplex.withLock { $0 = newValue } }
    }
    /// Half a second of voice clearly above the room and above what echo cancelling leaves of
    /// Chirkut's own voice (up to 0.04 in a single tenth of a second, 0.003 to 0.006 most of the
    /// time, measured 2026-12-09). Called once per stretch of speech, on the microphone's thread.
    var onVoice: (@Sendable () -> Void)?
    static let voiceLevel: Float = 0.012, voiceSeconds = 0.5
    /// The microphone gives nothing at all.
    var onSilent: (@Sendable () -> Void)?
    private var silence = SilenceWatch()
    private var voiced = 0.0, toldVoice = false
    private let lock = NSLock()

    /// From the capture session (`fromDuplex` false) or the echo-cancelling engine. Only the chosen one counts.
    func hear(_ buffer: AVAudioPCMBuffer, fromDuplex: Bool = false) {
        guard fromDuplex == takesDuplex else { return }
        lock.lock(); defer { lock.unlock() }
        guard let sound = convert(buffer), sound.frameLength > 0 else { return }
        let seconds = Double(sound.frameLength) / output.sampleRate
        let level = Self.level(sound), event = gate.hear(level, seconds: seconds, chirkutSpeaks: VoiceMeter.level > 0.004)
        // Only the plain microphone: echo cancelling gives true zeros in a quiet room.
        if !fromDuplex, silence.hear(level, seconds: seconds) { onSilent?() }
        // A word has short gaps: they slow the count down, they do not reset it.
        voiced = level > max(Self.voiceLevel, gate.noise * 3) ? voiced + seconds : max(0, voiced - seconds * 0.5)
        if voiced >= Self.voiceSeconds, !toldVoice { toldVoice = true; onVoice?() }
        if voiced == 0 { toldVoice = false }
        if let path = Self.statsFile {
            statsCount += 1; statsMax = max(statsMax, level)
            if statsCount == 10 {
                let line = "\(Date().formatted(date: .omitted, time: .standard)) mic max=\(String(format: "%.4f", statsMax)) noise=\(String(format: "%.4f", gate.noise)) open=\(gate.isOpen)\n"
                if let file = FileHandle(forWritingAtPath: path) { file.seekToEndOfFile(); file.write(Data(line.utf8)); try? file.close() }
                statsCount = 0; statsMax = 0
            }
        }
        if gate.isOpen || event == .pause || hearsEverything {
            for ready in before + [sound] {
                continuation.yield(AnalyzerInput(buffer: ready))
                given += Double(ready.frameLength) / output.sampleRate
                keep(ready)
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

    /// The sound of the phrase being said, 16 kHz, for a second look once it ends (the second
    /// recogniser, the voice print). Up to 30 s; nothing is kept after it is taken.
    private var phrase: [Float] = []
    /// Where `phrase` begins on the recogniser's clock (seconds of sound given to it).
    private var phraseStart = 0.0
    static let phraseLimit = 16000 * 12

    private func keep(_ buffer: AVAudioPCMBuffer) {
        let count = Int(buffer.frameLength)
        if phrase.isEmpty { phraseStart = given - Double(count) / output.sampleRate }
        if let data = buffer.floatChannelData?[0] { phrase += UnsafeBufferPointer(start: data, count: count) }
        else if let data = buffer.int16ChannelData?[0] { phrase += UnsafeBufferPointer(start: data, count: count).map { Float($0) / 32768 } }
        if phrase.count > Self.phraseLimit {
            let extra = phrase.count - Self.phraseLimit
            phrase.removeFirst(extra)
            phraseStart += Double(extra) / 16000
        }
    }

    /// What was heard since the last time, from a quarter second before `start` (the recogniser's
    /// time for the first word) when given, and forgets it.
    func takePhrase(from start: Double? = nil) -> [Float] {
        lock.lock(); defer { lock.unlock() }
        defer { phrase = [] }
        guard output.sampleRate == 16000 else { return [] }
        guard let start else { return phrase }
        let skip = min(phrase.count, max(0, Int((start - 0.25 - phraseStart) * 16000)))
        return Array(phrase.dropFirst(skip))
    }

    static func level(_ buffer: AVAudioPCMBuffer) -> Float {
        let count = Int(buffer.frameLength)
        var sum: Float = 0
        if let samples = buffer.int16ChannelData?[0] { for i in 0..<count { let v = Float(samples[i]) / 32768; sum += v * v } }
        else if let samples = buffer.floatChannelData?[0] { for i in 0..<count { sum += samples[i] * samples[i] } }
        return count == 0 ? 0 : (sum / Float(count)).squareRoot()
    }
}

/// Other apps recording from a microphone: the user is dictating, in a call or recording, and is
/// not talking to Chirkut (2026-12-09: it answered what was dictated into another app).
public enum OtherRecorders {
    /// Their bundle ids (or process ids when there is none); empty when only Chirkut records.
    public static func now() -> [String] {
        func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
            AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        }
        var list = address(kAudioHardwarePropertyProcessObjectList), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &list, 0, nil, &size) == noErr, size > 0 else { return [] }
        var processes = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &list, 0, nil, &size, &processes) == noErr else { return [] }
        let mine = ProcessInfo.processInfo.processIdentifier
        return processes.compactMap { process in
            var running = address(kAudioProcessPropertyIsRunningInput), on: UInt32 = 0, length = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(process, &running, 0, nil, &length, &on) == noErr, on != 0 else { return nil }
            var pidAddress = address(kAudioProcessPropertyPID), pid: pid_t = 0
            length = UInt32(MemoryLayout<pid_t>.size)
            guard AudioObjectGetPropertyData(process, &pidAddress, 0, nil, &length, &pid) == noErr, pid != mine else { return nil }
            var bundleAddress = address(kAudioProcessPropertyBundleID), bundle: Unmanaged<CFString>?
            length = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            let name = AudioObjectGetPropertyData(process, &bundleAddress, 0, nil, &length, &bundle) == noErr ? bundle?.takeRetainedValue() as String? : nil
            let regular = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            guard counts(name, isRegular: NSRunningApplication(processIdentifier: pid)?.activationPolicy == .regular, regularApps: regular.compactMap(\.bundleIdentifier)) else { return nil }
            return name.flatMap { $0.isEmpty ? nil : $0 } ?? "pid \(pid)"
        }
    }

    /// Only an app the person could be talking in counts: one with a Dock presence (Zoom, FaceTime,
    /// a browser), or a helper of one (Chrome's audio runs in com.google.Chrome.helper). Background
    /// services do not: macOS 27's MediaRemoteUIService keeps the microphone open by itself, and
    /// Chirkut took it for a call, stepped aside and ignored its talk key (2026-12-11).
    static func counts(_ bundle: String?, isRegular: Bool, regularApps: [String]) -> Bool {
        if isRegular { return true }
        guard let bundle, !bundle.isEmpty else { return false }
        return regularApps.contains { bundle == $0 || bundle.hasPrefix($0 + ".") }
    }
}

/// Learns how dictation mishears the name from the user: a short call that did not wake it ("hey
/// nature"), followed within seconds by one that did, twice. Only exact phrases, never a fuzzy
/// match: fuzzy name matching made other assistants wake on ordinary words.
public struct NameLearner {
    public static let missesKey = "voice.wakeMisses"
    static let window: TimeInterval = 8
    static let needed = 2
    private let store: UserDefaults
    private var pending: (phrase: String, at: Date)?

    public init(store: UserDefaults = .standard) { self.store = store }

    /// "Hey" and one word, that is not something people say to each other.
    public static func candidate(_ heard: String) -> String? {
        let text = WakeMatcher.plain(heard), words = text.split(separator: " ")
        guard words.count == 2, String(words[0]).range(of: "^(?:hey|he|hi|hai|hay|ey|ei|eh|aye|ok|okay|हे|अरे)$", options: .regularExpression) != nil else { return nil }
        return WakeMatcher.teachable(text)
    }

    /// A phrase was heard that did not wake it.
    public mutating func missed(_ heard: String, at time: Date = .now) {
        guard let phrase = Self.candidate(heard) else { return }
        pending = (phrase, time)
    }

    /// It woke: the phrase to learn now, if the miss just before it has happened often enough.
    public mutating func woke(at time: Date = .now) -> String? {
        defer { pending = nil }
        guard let miss = pending, time.timeIntervalSince(miss.at) <= Self.window else { return nil }
        var counts = store.dictionary(forKey: Self.missesKey) as? [String: Int] ?? [:]
        let count = (counts[miss.phrase] ?? 0) + 1
        counts[miss.phrase] = count >= Self.needed ? nil : count
        store.set(counts, forKey: Self.missesKey)
        return count >= Self.needed ? miss.phrase : nil
    }
}
