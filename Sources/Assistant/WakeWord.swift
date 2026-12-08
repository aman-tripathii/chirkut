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
    private static let greeting = "(?:hey|he|hi|hay|ey|arre|are|ok|okay|play|हे|अरे)"
    private static let name = "(?:ch[aeiou]{1,2}r?[aeiou]?\\s?k[kaeiou]{1,3}(?:ta?|d)?|cheer\\s?(?:cut|kut)|shortcut|jerku|चिरकुट|चिरकूट)"

    public var learned: [String]
    public init(learned: [String] = []) { self.learned = learned }

    /// The words after the last wake words ("" when nothing follows yet); nil without them.
    public func command(in heard: String) -> String? {
        let text = Self.plain(heard)
        let own = learned.map(NSRegularExpression.escapedPattern).joined(separator: "|")
        let pattern = "(?:^|\\s)(?:\(Self.greeting)\\s\(Self.name)\(own.isEmpty ? "" : "|" + own))(?=\\s|$)"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let last = regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).last, let range = Range(last.range, in: text) else { return nil }
        return text[range.upperBound...].trimmingCharacters(in: .whitespaces)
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

    private var engine: AVAudioEngine?
    private var analyzer: SpeechAnalyzer?
    private var ear: WakeEar?
    private var results: Task<Void, Never>?
    private var observer: NSObjectProtocol?
    private var text = ""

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
        do {
            try await VoiceInput.requestMicrophone()
            // Always the Mac's own microphone: opening a Bluetooth headset's would turn its music to phone quality.
            guard let device = Self.builtInMicrophone() else { throw VoiceError.noMicrophone }
            let ear = try await listen()
            guard isRunning else { return }
            let engine = AVAudioEngine(), input = engine.inputNode
            var id = device
            guard let unit = input.audioUnit, AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr else { throw VoiceError.noMicrophone }
            let format = input.outputFormat(forBus: 0)
            guard format.channelCount > 0, format.sampleRate > 0 else { throw VoiceError.noMicrophone }
            input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(format.sampleRate * SpeechGate.chunk), format: format, block: ear.tapBlock())
            engine.prepare()
            try engine.start()
            self.engine = engine
            observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onInterrupted?() }
            }
        } catch {
            stop()
            throw error
        }
    }

    /// Everything but the microphone, so a test can play a file into it.
    func listen() async throws -> WakeEar {
        let transcriber = try await Self.transcriber()
        guard try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) == nil else { throw VoiceError.needsModel(VoiceInput.displayName(VoiceInput.preferredLocale)) }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw VoiceError.noMicrophone }
        let analyzer = SpeechAnalyzer(modules: [transcriber]), context = AnalysisContext()
        context.contextualStrings[.general] = ["Hey Chirkut", "Chirkut"]
        try await analyzer.setContext(context)
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(100))
        let ear = WakeEar(output: format, continuation: continuation) { [weak self] in Task { @MainActor in await self?.paused() } }
        try await analyzer.start(inputSequence: stream)
        self.analyzer = analyzer
        self.ear = ear
        results = Task { @MainActor [weak self] in
            do {
                for try await result in transcriber.results {
                    guard let self, !result.isFinal else { continue }
                    let heard = String(result.text.characters)
                    guard heard != self.text else { continue }
                    self.text = heard
                    self.onEvent?(.heard(heard))
                }
            } catch { self?.onInterrupted?() }
        }
        return ear
    }

    private func paused() async {
        let said = text
        text = ""
        if !said.isEmpty { onEvent?(.pause(said)) }
        // This engine never ends a phrase by itself; without this the text would grow for ever.
        try? await analyzer?.finalize(through: nil)
        text = ""
    }

    public func stop() {
        isRunning = false
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        ear?.finish()
        ear = nil
        results?.cancel()
        results = nil
        text = ""
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
        analyzer = nil
    }

    static func builtInMicrophone() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return nil }
        var devices = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &devices) == noErr else { return nil }
        return devices.first { device in
            var transport: UInt32 = 0, length = UInt32(MemoryLayout<UInt32>.size), streams: UInt32 = 0
            var kind = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var inputs = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
            return AudioObjectGetPropertyData(device, &kind, 0, nil, &length, &transport) == noErr && transport == kAudioDeviceTransportTypeBuiltIn
                && AudioObjectGetPropertyDataSize(device, &inputs, 0, nil, &streams) == noErr && streams > 0
        }
    }
}

/// Microphone buffers to the analyzer's format, through the gate. Runs on the audio thread.
final class WakeEar: @unchecked Sendable {
    private let output: AVAudioFormat
    private let continuation: AsyncStream<AnalyzerInput>.Continuation
    private let onPause: @Sendable () -> Void
    private var converter: AVAudioConverter?
    private var gate = SpeechGate()
    private var before: [AVAudioPCMBuffer] = []

    init(output: AVAudioFormat, continuation: AsyncStream<AnalyzerInput>.Continuation, onPause: @escaping @Sendable () -> Void) {
        self.output = output; self.continuation = continuation; self.onPause = onPause
    }

    nonisolated func tapBlock() -> AVAudioNodeTapBlock { { @Sendable [self] buffer, _ in hear(buffer) } }

    func finish() { continuation.finish() }

    func hear(_ buffer: AVAudioPCMBuffer) {
        guard let sound = convert(buffer), sound.frameLength > 0 else { return }
        let event = gate.hear(Self.level(sound), seconds: Double(sound.frameLength) / output.sampleRate)
        if gate.isOpen || event == .pause {
            for early in before { continuation.yield(AnalyzerInput(buffer: early)) }
            before = []
            continuation.yield(AnalyzerInput(buffer: sound))
        } else {
            before = (before + [sound]).suffix(5)
        }
        if event == .pause { onPause() }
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
