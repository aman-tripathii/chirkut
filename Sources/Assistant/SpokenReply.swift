import AVFoundation
import Foundation
import NaturalLanguage

/// Reads a chat answer aloud with macOS's own voices. Nothing is recorded or sent.
@MainActor
public final class SpokenReply {
    public static let enabledKey = "voice.spokenReplies"
    /// Past this, the rest of the answer is for reading.
    nonisolated static let limit = 700

    private let synthesizer = AVSpeechSynthesizer()

    public init() {}

    public func speak(_ answer: String) {
        stop()
        let text = Self.speakable(answer)
        guard !text.isEmpty else { return }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.voice(for: text)
        synthesizer.speak(utterance)
    }

    public var isSpeaking: Bool { synthesizer.isSpeaking }

    public func stop() { synthesizer.stopSpeaking(at: .immediate) }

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
        guard let language = language(of: text), !own.hasPrefix(language) else { return AVSpeechSynthesisVoice(language: own) }
        return AVSpeechSynthesisVoice(language: language)
            ?? AVSpeechSynthesisVoice.speechVoices().first { $0.language.hasPrefix(language) }
            ?? AVSpeechSynthesisVoice(language: own)
    }
}
