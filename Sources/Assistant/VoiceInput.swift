import AVFoundation
import Foundation
import Speech

// Voice (docs/ASSISTANT-PLAN.md step E): push-to-talk, transcribed on this Mac with macOS 26's
// SpeechAnalyzer + SpeechTranscriber. Audio never leaves the Mac and is never saved; only the
// text goes to the chat, the same as typing it.

/// Finished phrases plus the phrase still being heard (which the recogniser may still revise).
public struct VoiceTranscript: Equatable {
    private(set) var finished = ""
    private(set) var pending = ""

    mutating func apply(_ text: String, isFinal: Bool) {
        if isFinal {
            finished = Self.join(finished, text)
            pending = ""
        } else {
            pending = text
        }
    }

    var text: String { Self.join(finished, pending) }

    public static func join(_ a: String, _ b: String) -> String {
        let a = a.trimmingCharacters(in: .whitespaces), b = b.trimmingCharacters(in: .whitespaces)
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        return a + " " + b
    }
}

public enum VoiceError: LocalizedError, Equatable {
    case microphoneDenied
    case unsupportedLanguage(String)
    /// Apple's on-device speech model for this language is not on the Mac yet.
    case needsModel(String)
    case noMicrophone

    public var errorDescription: String? {
        switch self {
        case .microphoneDenied:
            "Chirkut needs the microphone to hear you: System Settings, Privacy & Security, Microphone, then turn on Chirkut."
        case .unsupportedLanguage(let name):
            "On-device speech does not support \(name) yet."
        case .needsModel(let name):
            "Apple's on-device speech model for \(name) is not on this Mac yet. Download it in Settings, Listening, Language."
        case .noMicrophone:
            "No microphone is available."
        }
    }
}

/// Listens while held; returns the text when released.
@MainActor
public final class VoiceInput {
    /// Stops on its own after this, in case the key release was missed.
    public static let maxDuration: Duration = .seconds(60)
    public static let languageKey = "voice.language"

    public private(set) var isListening = false
    private var engine: AVAudioEngine?
    private var analyzer: SpeechAnalyzer?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<String, Never>?
    private var limitTask: Task<Void, Never>?
    /// Called when the time limit ends a session on its own.
    public var onTimeLimit: (() -> Void)?
    /// Words the recogniser should expect (the front app's name), besides Chirkut's own.
    public var hints: [String] = []
    private var deviceChange: NSObjectProtocol?
    /// This session's limit; the prompter listens for much longer than a dictation.
    public var maxDuration: Duration = VoiceInput.maxDuration

    public init() {}

    /// The chosen language, or the Mac's own when none is chosen.
    public static var preferredLocale: Locale {
        UserDefaults.standard.string(forKey: languageKey).map(Locale.init(identifier:)) ?? .current
    }

    public static func displayName(_ locale: Locale) -> String {
        Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
    }

    /// The transcriber for the preferred language, if the Mac supports it.
    static func transcriber() async throws -> (SpeechTranscriber, Locale) {
        let wanted = preferredLocale
        guard SpeechTranscriber.isAvailable,
              await SpeechTranscriber.supportedLocale(equivalentTo: wanted) != nil else {
            throw VoiceError.unsupportedLanguage(displayName(wanted))
        }
        // An installed model of the same language stands in until the right one is downloaded.
        let choice = await SpeechLanguage.forTranscription()
        return (SpeechTranscriber(locale: choice.use, preset: .progressiveTranscription), choice.use)
    }

    /// Whether the language's model is on the Mac (nil: the language is not supported).
    public static func modelInstalled() async -> Bool? {
        guard let (transcriber, _) = try? await transcriber() else { return nil }
        return (try? await AssetInventory.assetInstallationRequest(supporting: [transcriber])) == nil
    }

    /// Downloads Apple's speech model for the preferred language through the system. Only ever
    /// called from a button the user pressed.
    public static func downloadModel() async throws { try await SpeechLanguage.download() }

    public static func requestMicrophone() async throws {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return
        case .notDetermined:
            if await AVCaptureDevice.requestAccess(for: .audio) { return }
            throw VoiceError.microphoneDenied
        default: throw VoiceError.microphoneDenied
        }
    }

    /// Starts listening. `onText` gets the transcript so far, on every change.
    public func start(onText: @escaping @MainActor (String) -> Void) async throws {
        guard !isListening else { return }
        isListening = true
        do {
            try await Self.requestMicrophone()
            let (transcriber, locale) = try await Self.transcriber()
            if try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) != nil {
                throw VoiceError.needsModel(Self.displayName(locale))
            }
            guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
                throw VoiceError.unsupportedLanguage(Self.displayName(locale))
            }
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            let context = AnalysisContext()
            context.contextualStrings[.general] = ["Chirkut"] + hints
            try await analyzer.setContext(context)
            try await analyzer.prepareToAnalyze(in: format)
            // Released while the model was loading: stop here.
            guard isListening else { await analyzer.cancelAndFinishNow(); return }

            let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .unbounded)
            let engine = AVAudioEngine()
            let input = engine.inputNode
            let inputFormat = input.outputFormat(forBus: 0)
            guard inputFormat.channelCount > 0, inputFormat.sampleRate > 0 else { throw VoiceError.noMicrophone }
            let feed = AudioFeed(from: inputFormat, to: format, continuation: continuation)
            input.installTap(onBus: 0, bufferSize: 4096, format: inputFormat, block: feed.tapBlock())
            engine.prepare()
            try engine.start()
            // The microphone changed (headphones in or out): what was heard so far is sent, rather
            // than the engine stopping silently mid-sentence (Clicky PR #156).
            deviceChange = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if self?.isListening == true { self?.onTimeLimit?() } }
            }
            // Held here first, so a release during the next await tears all of it down.
            self.engine = engine
            self.analyzer = analyzer
            self.continuation = continuation
            try await analyzer.start(inputSequence: stream)
            guard isListening else { return }   // released meanwhile; stop() already cleaned up
            resultsTask = Task { @MainActor in
                var transcript = VoiceTranscript()
                do {
                    for try await result in transcriber.results {
                        transcript.apply(String(result.text.characters), isFinal: result.isFinal)
                        onText(transcript.text)
                    }
                } catch {}
                return transcript.text
            }
            limitTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: self?.maxDuration ?? Self.maxDuration)
                guard !Task.isCancelled, let self, self.isListening else { return }
                self.onTimeLimit?()
            }
        } catch {
            teardownAudio()
            continuation?.finish()
            continuation = nil
            await analyzer?.cancelAndFinishNow()
            analyzer = nil
            isListening = false
            throw error
        }
    }

    /// Stops listening and returns everything heard.
    public func stop() async -> String {
        guard isListening else { return "" }
        isListening = false
        limitTask?.cancel()
        teardownAudio()
        continuation?.finish()
        continuation = nil
        if let analyzer {
            // Bounded: a stuck finalize must not leave the notch waiting forever.
            let finalize = Task { try? await analyzer.finalizeAndFinishThroughEndOfInput() }
            let guardTask = Task { try? await Task.sleep(for: .seconds(4)); finalize.cancel(); await analyzer.cancelAndFinishNow() }
            _ = await finalize.value
            guardTask.cancel()
        }
        analyzer = nil
        let text = await resultsTask?.value ?? ""
        resultsTask = nil
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Stops and throws away what was heard.
    public func cancel() async {
        guard isListening else { return }
        isListening = false
        limitTask?.cancel()
        teardownAudio()
        continuation?.finish()
        continuation = nil
        await analyzer?.cancelAndFinishNow()
        analyzer = nil
        resultsTask?.cancel()
        resultsTask = nil
    }

    private func teardownAudio() {
        if let deviceChange { NotificationCenter.default.removeObserver(deviceChange) }
        deviceChange = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }
}

/// Converts microphone buffers to the analyzer's format on the audio thread.
private final class AudioFeed: @unchecked Sendable {
    private let converter: AVAudioConverter?
    private let output: AVAudioFormat
    private let continuation: AsyncStream<AnalyzerInput>.Continuation

    init(from input: AVAudioFormat, to output: AVAudioFormat, continuation: AsyncStream<AnalyzerInput>.Continuation) {
        self.converter = input == output ? nil : AVAudioConverter(from: input, to: output)
        self.output = output
        self.continuation = continuation
    }

    /// The tap runs on a real-time audio thread. Built here, outside any actor, so Swift does not
    /// treat it as main-actor code (that check traps on the audio thread).
    nonisolated func tapBlock() -> AVAudioNodeTapBlock {
        { @Sendable [self] buffer, _ in self.push(buffer) }
    }

    func push(_ buffer: AVAudioPCMBuffer) {
        guard let converter else {
            continuation.yield(AnalyzerInput(buffer: buffer))
            return
        }
        let ratio = output.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1024
        guard let converted = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return }
        var supplied = false
        var error: NSError?
        converter.convert(to: converted, error: &error) { _, status in
            if supplied {
                status.pointee = .noDataNow
                return nil
            }
            supplied = true
            status.pointee = .haveData
            return buffer
        }
        if error == nil, converted.frameLength > 0 { continuation.yield(AnalyzerInput(buffer: converted)) }
    }
}
