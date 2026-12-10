import Foundation

/// Lyrics for the playing track, for the Music tab and the line under the notch (the lyrics notch
/// images). Agent-agnostic like the rest of NotchShell: the app maps a lyrics source onto it.
public struct IslandLyrics: Equatable, Sendable {
    public struct Word: Equatable, Sendable {
        public let text: String
        public let start: Double
        public let end: Double
        public init(text: String, start: Double, end: Double) { self.text = text; self.start = start; self.end = end }
    }

    public struct Line: Equatable, Sendable {
        public let text: String
        public let start: Double
        public let end: Double?
        public let words: [Word]
        public init(text: String, start: Double, end: Double?, words: [Word] = []) {
            self.text = text; self.start = start; self.end = end; self.words = words
        }
    }

    public enum Status: Equatable, Sendable {
        /// Looking them up ("Waiting for lyric").
        case loading
        case found
        /// The words without timing: the Music tab lists them, the closed island does not.
        case plain
        /// None for this track ("Lyric not found").
        case notFound
    }

    /// The track these belong to, so a late answer for the previous song is never shown.
    public let title: String
    public let status: Status
    public let lines: [Line]
    /// How fast the words come, as a pace for the level meters: 0.75 for a slow, sparse song to
    /// 1.35 for dense rap. Nil without timed lines or with too little singing to judge.
    public let tempo: Double?

    public init(title: String, status: Status, lines: [Line] = []) {
        self.title = title
        self.status = status
        self.lines = lines
        tempo = status == .found ? Self.tempo(of: lines) : nil
    }

    /// Words per second over the sung part, mapped onto the meters' range. A gap longer than 12
    /// seconds between lines is a break (an instrumental, a solo) and does not count.
    static func tempo(of lines: [Line]) -> Double? {
        guard lines.count >= 6 else { return nil }
        var words = 0, seconds = 0.0
        for (line, next) in zip(lines, lines.dropFirst()) {
            let gap = next.start - line.start
            let count = line.text.split(whereSeparator: \.isWhitespace).count
            guard gap > 0, gap <= 12, count > 0 else { continue }
            words += count
            seconds += gap
        }
        guard seconds >= 20 else { return nil }
        let rate = Double(words) / seconds
        // About 1 word a second is a ballad, 2 is pop, 3.5 and more is rap.
        return min(max(0.75 + (rate - 1.2) * 0.35, 0.75), 1.35)
    }

    /// The line being sung at `time` (seconds): the last one that has started. Nil before the first.
    public func index(at time: Double) -> Int? {
        guard status == .found else { return nil }
        var low = 0, high = lines.count - 1, found: Int?
        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].start <= time { found = mid; low = mid + 1 } else { high = mid - 1 }
        }
        return found
    }

    /// How much of line `index` has been sung at `time`, 0…1, measured in characters: word by word
    /// when the words have times, otherwise spread evenly over the line's length.
    public func progress(_ index: Int, at time: Double) -> Double {
        guard lines.indices.contains(index) else { return 0 }
        let line = lines[index]
        let total = Double(max(line.text.count, 1))
        if !line.words.isEmpty {
            var sung = 0.0
            for word in line.words {
                if time >= word.end { sung += Double(word.text.count) }
                else if time > word.start, word.end > word.start {
                    sung += Double(word.text.count) * (time - word.start) / (word.end - word.start)
                    break
                } else { break }
            }
            return min(max(sung / total, 0), 1)
        }
        let end = line.end ?? (index + 1 < lines.count ? lines[index + 1].start : line.start + 4)
        guard end > line.start else { return 1 }
        // The words take about 85% of the gap; the rest is a breath before the next line.
        return min(max((time - line.start) / ((end - line.start) * 0.85), 0), 1)
    }
}
