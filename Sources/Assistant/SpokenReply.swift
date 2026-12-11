import AVFoundation
import Foundation
import NaturalLanguage

/// Reads a chat answer aloud with macOS's own voices. Nothing is recorded or sent.
@MainActor
public final class SpokenReply {
    public static let enabledKey = "voice.spokenReplies"
    /// The voice the user chose (its identifier); none means the most natural one installed.
    public static let voiceKey = "voice.identifier"
    /// Past this, the rest of the answer is for reading.
    nonisolated static let limit = 700

    private let synthesizer = AVSpeechSynthesizer()
    private let ear = Ear()
    /// What of the answer being written has been given to the voice already.
    private var said = ""
    private var isWriting = false
    /// Sentences given to the voice and not yet read out. Counted here: when the last one ends, the
    /// synthesizer still says it is speaking, and nothing follows.
    private var waiting: Set<ObjectIdentifier> = []
    /// The answer last read out, to tell its echo from the user.
    public private(set) var lastSpoken = ""
    private var voice: AVSpeechSynthesisVoice?
    /// The whole answer has been read out (not called when it was stopped).
    public var onFinished: (() -> Void)?

    public init() {
        synthesizer.delegate = ear
        ear.onEnd = { [weak self] utterance in Task { @MainActor in self?.ended(utterance) } }
    }

    public func speak(_ answer: String) {
        stop()
        hear(answer, isComplete: true)
    }

    /// The answer so far, while it is still being written: each sentence is read as soon as it is
    /// complete, so the voice starts after the first one, not after the last.
    public func hear(_ answer: String, isComplete: Bool) {
        let text = UserProfile.load().spoken(Self.speakable(answer))
        isWriting = !isComplete
        lastSpoken = text
        if let next = Self.next(in: text, after: said, isComplete: isComplete) {
            // One voice for the whole answer, chosen once there is enough to tell the language.
            if voice == nil, isComplete || text.count > 40 { voice = Self.voice(for: text) }
            said = Self.joined(said, next, in: text)
            if let chosen = Self.packVoice { for sentence in Self.sentences(next) { speak(sentence, as: chosen) } } else { speak(Acting.hidden(next), with: voice ?? Self.voice(for: text)) }
        }
        if isComplete { said = ""; voice = nil; if waiting.isEmpty { onFinished?() } }
    }

    private func speak(_ text: String, with voice: AVSpeechSynthesisVoice?) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        let id = ObjectIdentifier(utterance)
        waiting.insert(id)
        guard DuplexAudio.shared.isRunning else { return synthesizer.speak(utterance) }
        // In a conversation: made into sound here and played by the echo-cancelling engine.
        // Written on the synthesizer's own thread: the callback must not belong to the main actor.
        synthesizer.write(utterance, toBufferCallback: Self.collecting { [weak self] samples, rate in
            guard let self, self.waiting.contains(id) else { return }
            DuplexAudio.shared.play(samples, rate: rate, semitones: 0) { [weak self] in self?.ended(id) }
        })
    }

    /// Gathers one sentence's sound, then hands it over on the main actor.
    nonisolated private static func collecting(_ done: @escaping @MainActor ([Float], Double) -> Void) -> AVSpeechSynthesizer.BufferCallback {
        let sound = Collected()
        return { buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer else { return }
            if pcm.frameLength > 0 { return sound.add(pcm) }
            let (samples, rate) = sound.all()
            Task { @MainActor in done(samples, rate) }
        }
    }

    /// The pieces of one sentence as the synthesizer writes them.
    private final class Collected: @unchecked Sendable {
        private let lock = NSLock()
        private var samples: [Float] = [], rate = 22050.0
        func add(_ buffer: AVAudioPCMBuffer) {
            lock.lock(); defer { lock.unlock() }
            rate = buffer.format.sampleRate
            let count = Int(buffer.frameLength)
            if let data = buffer.floatChannelData?[0] { samples += UnsafeBufferPointer(start: data, count: count) }
            else if let data = buffer.int16ChannelData?[0] { samples += UnsafeBufferPointer(start: data, count: count).map { Float($0) / 32768 } }
        }
        func all() -> ([Float], Double) { lock.lock(); defer { lock.unlock() }; return (samples, rate) }
    }

    /// A voice from the pack: each sentence is made after the one before it, and played in order.
    /// One it cannot say is read by a Mac voice.
    private func speak(_ sentence: String, as chosen: (pack: VoicePack, name: String, semitones: Float)) {
        let token = Token(), id = ObjectIdentifier(token)
        tokens[id] = token
        waiting.insert(id)
        let before = making
        making = Task { [weak self] in
            await before?.value
            guard let self, self.waiting.contains(id) else { return }
            do {
                var sound: [Float] = []
                for phrase in Acting.phrases(sentence, isSerious: AssistantInstructions.isSerious) {
                    sound += Acting.performed(try await chosen.pack.engine.speech(phrase.text, voice: chosen.name, feeling: phrase.feeling), rate: chosen.pack.rate, pause: phrase.pause, tone: phrase.tone)
                }
                guard self.waiting.contains(id) else { return }
                try self.player.play(sound, rate: chosen.pack.rate, semitones: chosen.semitones) { [weak self] in self?.ended(id) }
            } catch {
                guard self.waiting.contains(id) else { return }
                self.speak(Acting.hidden(sentence), with: Self.voice(for: sentence))
                self.ended(id)
            }
        }
    }
    private final class Token {}
    private var tokens: [ObjectIdentifier: Token] = [:]
    private var making: Task<Void, Never>?
    private let player = SpeechPlayer()

    /// The chosen pack voice, when the pack is installed.
    static var packVoice: (pack: VoicePack, name: String, semitones: Float)? {
        guard let id = UserDefaults.standard.string(forKey: voiceKey) ?? FirstRun.voiceID as String?, let pack = VoicePack.all.first(where: { id.hasPrefix($0.prefix) }), pack.isReady else { return nil }
        let parts = id.dropFirst(pack.prefix.count).split(separator: "@")
        return (pack, String(parts[0]), parts.count > 1 ? Float(parts[1]) ?? 0 : 0)
    }

    /// Starts the pack's engine ahead of the first answer.
    public func warm() { Self.packVoice?.pack.engine.warm() }

    nonisolated static func sentences(_ text: String) -> [String] {
        var out: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { part, _, _, _ in
            if let part = part?.trimmingCharacters(in: .whitespacesAndNewlines), !part.isEmpty { out.append(part) }
        }
        return out
    }

    /// The complete sentences of `text` not yet said; all the rest once it is complete. Nil when
    /// there is nothing new, or the text no longer starts with what was said.
    nonisolated static func next(in text: String, after said: String, isComplete: Bool) -> String? {
        guard text.hasPrefix(said) else { return nil }
        var rest = text.dropFirst(said.count)
        if !isComplete {
            // A sentence is complete once something follows its end.
            guard let end = rest.indices.dropLast().last(where: { ".!?।\n".contains(rest[$0]) && rest[rest.index(after: $0)].isWhitespace }) else { return nil }
            rest = rest[...end]
        }
        let next = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        return next.count > 1 ? next : nil
    }

    /// `said` grown to the end of `next` inside `text`.
    nonisolated static func joined(_ said: String, _ next: String, in text: String) -> String {
        guard let range = text.range(of: next, range: text.index(text.startIndex, offsetBy: said.count)..<text.endIndex) else { return text }
        return String(text[..<range.upperBound])
    }

    /// How loud the voice is right now, for the character's mouth; nil when Chirkut speaks with a
    /// Mac voice it cannot measure (the mouth then keeps its own rhythm).
    public var voiceLevel: Float? {
        if synthesizer.isSpeaking { return nil }
        return VoiceMeter.level
    }

    public var isSpeaking: Bool { !waiting.isEmpty || isWriting && !said.isEmpty }

    public func stop() {
        said = ""; voice = nil; isWriting = false
        waiting = []
        tokens = [:]
        making?.cancel()
        making = nil
        player.stop()
        synthesizer.stopSpeaking(at: .immediate)
    }

    /// The answer will not grow any more (it failed, for one).
    public func close() { isWriting = false }

    private func ended(_ utterance: ObjectIdentifier) {
        // Not one of these: it was stopped, or a sample from Settings.
        guard waiting.remove(utterance) != nil else { return }
        tokens[utterance] = nil
        if waiting.isEmpty, !isWriting { onFinished?() }
    }

    private final class Ear: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
        var onEnd: (@Sendable (ObjectIdentifier) -> Void)?
        func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { onEnd?(ObjectIdentifier(utterance)) }
    }

    /// The answer without what only makes sense on screen: tool steps, code blocks, Markdown marks
    /// and link addresses. A long answer ends at a sentence.
    nonisolated public static func speakable(_ answer: String) -> String {
        var inCode = false
        var lines: [String] = []
        for raw in answer.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") { inCode.toggle(); continue }
            if inCode || line.isEmpty || ["✓ ", "✗ ", "› "].contains(where: line.hasPrefix) { continue }
            lines.append(line
                .replacingOccurrences(of: #"^(#{1,6}|[-*•>])\s+"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
                .replacingOccurrences(of: #"https?://\S+"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\*\*|`"#, with: "", options: .regularExpression))
        }
        let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > limit else { return text }
        let head = text.prefix(limit)
        guard let end = head.lastIndex(where: { ".!?।\n".contains($0) }) else { return String(head) }
        return String(head[...end]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The installed voices for a language ("en-IN", or just "hi"), most natural first. macOS
    /// ships the small robotic ones; the natural ones are a free download in System Settings.
    public static func voices(for language: String) -> [AVSpeechSynthesisVoice] {
        let all = AVSpeechSynthesisVoice.speechVoices()
        let exact = all.filter { $0.language == language }
        let found = exact.isEmpty ? all.filter { $0.language.hasPrefix(language.prefix(2)) } : exact
        var seen = Set<String>()
        return found.filter { seen.insert($0.identifier).inserted }.sorted { ($0.quality.rawValue, $1.name) > ($1.quality.rawValue, $0.name) }
    }

    static func best(for language: String) -> AVSpeechSynthesisVoice? { voices(for: language).first }

    /// The voices worth offering: every voice of the Mac's own language, and the natural
    /// (enhanced or premium) ones of its other accents and of Hindi. Most natural first.
    public static func choices(for language: String) -> [AVSpeechSynthesisVoice] {
        var seen = Set<String>()
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language == language || $0.quality != .default && ($0.language.hasPrefix(language.prefix(2)) || $0.language.hasPrefix("hi")) }
            .filter { seen.insert($0.identifier).inserted }
            .sorted { a, b in
                if a.quality.rawValue != b.quality.rawValue { return a.quality.rawValue > b.quality.rawValue }
                if (a.language == language) != (b.language == language) { return a.language == language }
                return a.name < b.name
            }
    }

    /// Says a short line in one voice, for choosing.
    public func preview(_ voice: AVSpeechSynthesisVoice?) {
        stop()
        if let chosen = Self.packVoice {
            for line in ["Hello, I am Chirkut. This is how I sound.", "अरे वाह, मैं हिंदी भी बोलता हूँ।"] { speak(line, as: chosen) }
            return
        }
        let utterance = AVSpeechUtterance(string: "Hello, I am Chirkut. This is how I sound.")
        utterance.voice = voice
        synthesizer.speak(utterance)
    }

    /// The language the answer is written in; nil when it is too short to tell.
    nonisolated static func language(of text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let best = recognizer.languageHypotheses(withMaximum: 1).first, best.value > 0.6 else { return nil }
        return best.key.rawValue
    }

    /// The Mac's own voice when the answer is in its language, otherwise one that speaks it
    /// (a Hindi answer gets a Hindi voice).
    static func voice(for text: String) -> AVSpeechSynthesisVoice? {
        let own = AVSpeechSynthesisVoice.currentLanguageCode()
        guard let language = language(of: text), !own.hasPrefix(language) else {
            if let chosen = UserDefaults.standard.string(forKey: voiceKey).flatMap(AVSpeechSynthesisVoice.init(identifier:)) { return chosen }
            return best(for: own) ?? AVSpeechSynthesisVoice(language: own)
        }
        return best(for: language) ?? AVSpeechSynthesisVoice(language: own)
    }
}
