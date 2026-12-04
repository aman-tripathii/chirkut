import Foundation

/// The teleprompter's text logic: words for following a voice, lines for showing the script, and
/// where a speaker is from what they just said. Free of UI, so it is tested on its own.
public enum PrompterText {
    /// One shown line: its text and the script words it covers.
    public struct Line: Equatable, Sendable {
        public let text: String
        public let firstWord: Int
        public let wordCount: Int
    }

    /// Lowercased words without punctuation, for matching speech to the script.
    public static func normalize(_ text: String) -> [String] {
        text.lowercased()
            .split { !($0.isLetter || $0.isNumber || $0 == "'") }
            .map { $0.replacingOccurrences(of: "'", with: "") }
            .filter { !$0.isEmpty }
    }

    /// The script wrapped into lines of at most `maxChars` characters, keeping paragraphs apart
    /// (an empty line between them). Word indexes count the same words `normalize` finds.
    public static func lines(_ text: String, maxChars: Int) -> [Line] {
        var lines: [Line] = []
        var wordIndex = 0
        let paragraphs = text.components(separatedBy: .newlines)
        for (index, paragraph) in paragraphs.enumerated() {
            let tokens = paragraph.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            if tokens.isEmpty {
                if index > 0, lines.last?.text.isEmpty == false { lines.append(Line(text: "", firstWord: wordIndex, wordCount: 0)) }
                continue
            }
            var current: [String] = []
            var start = wordIndex
            var count = 0
            func flush() {
                guard !current.isEmpty else { return }
                lines.append(Line(text: current.joined(separator: " "), firstWord: start, wordCount: count))
                start += count
                current = []
                count = 0
            }
            for token in tokens {
                let length = current.reduce(0) { $0 + $1.count + 1 } + token.count
                if !current.isEmpty && length > maxChars { flush() }
                current.append(token)
                count += normalize(token).count
            }
            flush()
            wordIndex = start
        }
        return lines
    }

    /// Where the speaker is: the word after the last few words they said, searched near
    /// `position` so a common phrase elsewhere in the script never makes it jump. Nil when the
    /// words are not found nearby.
    public static func follow(spoken: String, script: [String], from position: Int, window: Int = 60) -> Int? {
        let said = normalize(spoken)
        guard !said.isEmpty, !script.isEmpty else { return nil }
        for length in stride(from: min(3, said.count), through: 1, by: -1) {
            let tail = Array(said.suffix(length))
            // A single word is weak evidence: only just ahead of where the reader is.
            let reach = length == 1 ? 4 : length == 2 ? 20 : window
            let lower = max(0, position - 6)
            let upper = min(script.count - length, position + reach)
            guard lower <= upper else { continue }
            for start in lower...upper where Array(script[start..<start + length]) == tail {
                return start + length
            }
        }
        return nil
    }
}
