import Foundation

/// Time-synced lyrics for one track: lines with start times, and words with their own times when
/// the source has them (LRCLIB's `lyricsfile`), so the island can sweep word by word.
public struct SyncedLyrics: Codable, Equatable, Sendable {
    public struct Word: Codable, Equatable, Sendable {
        public let text: String
        /// Seconds.
        public let start: Double
        public let end: Double
    }

    public struct Line: Codable, Equatable, Sendable {
        public let text: String
        /// Seconds.
        public let start: Double
        public let end: Double?
        public let words: [Word]
    }

    public let lines: [Line]

    public init(lines: [Line]) { self.lines = lines }

    /// Parses LRC: `[mm:ss.xx]text` lines, one or more stamps per line; other tags are skipped.
    /// Enhanced LRC is read too: a singer tag after the stamp (`v1:`, `F:`) is dropped, and a stamp
    /// before each word (`<00:13.094>मेरे <00:13.515>मन <00:14.805>`) gives the words their own times.
    /// LRCLIB serves both for some songs ("Taaron Se", 2026-12-15), and they used to show as raw text.
    public static func lrc(_ text: String) -> SyncedLyrics? {
        var lines: [(start: Double, text: String, words: [(String, Double, Double?)])] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            var rest = Substring(raw)
            var stamps: [Double] = []
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                if let seconds = Self.stamp(tag) { stamps.append(seconds) }
                rest = rest[rest.index(after: close)...]
            }
            let body = Self.withoutSinger(rest.trimmingCharacters(in: .whitespaces))
            let words = Self.timedWords(body)
            let plain = words.isEmpty ? body : words.map(\.0).joined()
            for stamp in stamps { lines.append((stamp, plain, words)) }
        }
        guard !lines.isEmpty else { return nil }
        let sorted = lines.sorted { $0.start < $1.start }
        return SyncedLyrics(lines: sorted.enumerated().map { index, entry in
            let end = index + 1 < sorted.count ? sorted[index + 1].start : nil
            // A line repeated under several stamps carries its words' times only where they belong.
            let words = entry.words.first.map { abs($0.1 - entry.start) < 1 } == true ? entry.words : []
            return Line(text: entry.text, start: entry.start, end: end,
                        words: words.map { Word(text: $0.0, start: $0.1, end: $0.2 ?? end ?? $0.1 + 1) })
        })
    }

    /// `v1: text`, `F: text`: the singer's tag in enhanced LRC, without the tag.
    static func withoutSinger(_ text: String) -> String {
        guard let range = text.range(of: #"^(v\d+|[FMD]):\s*"#, options: .regularExpression) else { return text }
        return String(text[range.upperBound...])
    }

    /// Words with their start and end (the next stamp) from `<mm:ss.xx>word` stamps; empty when the
    /// line has none. A stamp with no word after it only ends the word before.
    static func timedWords(_ text: String) -> [(String, Double, Double?)] {
        guard text.hasPrefix("<") else { return [] }
        var pieces: [(String, Double)] = []
        var rest = Substring(text)
        while rest.hasPrefix("<"), let close = rest.firstIndex(of: ">"),
              let start = Self.stamp(rest[rest.index(after: rest.startIndex)..<close]) {
            rest = rest[rest.index(after: close)...]
            let next = rest.firstIndex(of: "<") ?? rest.endIndex
            pieces.append((rest[..<next].trimmingCharacters(in: .whitespaces), start))
            rest = rest[next...]
        }
        let words = pieces.enumerated().compactMap { index, piece in
            piece.0.isEmpty ? nil : (piece.0, piece.1, index + 1 < pieces.count ? pieces[index + 1].1 : nil)
        }
        // Each word but the last keeps the space after it, as in the lyricsfile: the island measures
        // progress in characters of the line.
        return words.enumerated().map { index, word in (index + 1 < words.count ? word.0 + " " : word.0, word.1, word.2) }
    }

    /// `mm:ss.xx` (or `mm:ss`) as seconds; nil for metadata tags like `ar:Artist`.
    static func stamp(_ tag: Substring) -> Double? {
        let parts = tag.split(separator: ":")
        guard parts.count == 2, let minutes = Double(parts[0]), let seconds = Double(parts[1]) else { return nil }
        return minutes * 60 + seconds
    }

    /// Parses LRCLIB's `lyricsfile` (a small YAML document): `lines:` with `text`, `start_ms`,
    /// `end_ms`, and `words:` with the same keys. Only that shape is read.
    public static func lyricsFile(_ text: String) -> SyncedLyrics? {
        var lines: [Line] = []
        var line: (text: String, start: Double?, end: Double?, words: [Word])?
        var word: (text: String, start: Double?, end: Double?)?
        var inWords = false

        func closeWord() {
            if let w = word, let start = w.start { line?.words.append(Word(text: w.text, start: start, end: w.end ?? start)) }
            word = nil
        }
        func closeLine() {
            closeWord()
            if let l = line, let start = l.start { lines.append(Line(text: l.text, start: start, end: l.end, words: l.words)) }
            line = nil
            inWords = false
        }

        for raw in text.split(whereSeparator: \.isNewline) {
            let indent = raw.prefix { $0 == " " }.count
            let body = raw.drop { $0 == " " }
            if indent == 0 && body.hasPrefix("- text:") {
                closeLine()
                line = (Self.value(body.dropFirst(2)), nil, nil, [])
            } else if indent <= 2 && body.hasPrefix("- text:") && !inWords {
                closeLine()
                line = (Self.value(body.dropFirst(2)), nil, nil, [])
            } else if body.hasPrefix("words:") {
                inWords = true
            } else if inWords && body.hasPrefix("- text:") {
                closeWord()
                word = (Self.value(body.dropFirst(2)), nil, nil)
            } else if body.hasPrefix("start_ms:") || body.hasPrefix("end_ms:") {
                let ms = Double(Self.value(body)) .map { $0 / 1000 }
                let isStart = body.hasPrefix("start_ms:")
                if inWords && word != nil {
                    if isStart { word?.start = ms } else { word?.end = ms }
                } else if line != nil {
                    if isStart { line?.start = ms } else { line?.end = ms }
                }
            } else if indent == 0 && !body.isEmpty && !body.hasPrefix("-") && line != nil {
                closeLine()
            }
        }
        closeLine()
        return lines.isEmpty ? nil : SyncedLyrics(lines: lines.sorted { $0.start < $1.start })
    }

    /// The value after `key:`, without quotes; YAML's `\"` and `\\` escapes undone.
    static func value(_ line: Substring) -> String {
        guard let colon = line.firstIndex(of: ":") else { return "" }
        var text = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        if text.count >= 2, text.hasPrefix("\""), text.hasSuffix("\"") {
            text = String(text.dropFirst().dropLast())
                .replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
        } else if text.count >= 2, text.hasPrefix("'"), text.hasSuffix("'") {
            text = String(text.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        return text
    }
}

extension SyncedLyrics {
    /// The same lyrics with other scripts (Devanagari, Gurmukhi, Arabic...) in Latin letters, using
    /// macOS's own transliteration (ICU "Any-Latin"), without accents. Timings are unchanged.
    public func romanized() -> SyncedLyrics {
        SyncedLyrics(lines: lines.map { line in
            Line(text: Self.romanize(line.text), start: line.start, end: line.end,
                 words: line.words.map { Word(text: Self.romanize($0.text), start: $0.start, end: $0.end) })
        })
    }

    /// Latin text comes back unchanged; anything else is transliterated and stripped of accents
    /// ("जिंदगी" becomes "jindagi").
    public static func romanize(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { $0.properties.isAlphabetic && !$0.isASCII && !Self.isLatin($0) }) else { return text }
        let latin = text.applyingTransform(.toLatin, reverse: false) ?? text
        let plain = latin.applyingTransform(.stripDiacritics, reverse: false) ?? latin
        // ICU marks some syllable breaks with an apostrophe ("rahi'e"); drop it between letters.
        return plain.replacingOccurrences(of: #"(?<=\p{L})'(?=\p{L})"#, with: "", options: .regularExpression)
    }

    private static func isLatin(_ scalar: Unicode.Scalar) -> Bool {
        (0x00C0...0x024F).contains(scalar.value) || (0x1E00...0x1EFF).contains(scalar.value)
    }
}

/// Looks lyrics up live on LRCLIB (lrclib.net), a free public lyrics database. Sends only the
/// track's title, artist, album and length; no account, no key. One request at a time, as LRCLIB asks.
///
/// Falls back step by step: the exact song, a search, a search with the title's decorations
/// removed, a copy saved earlier, and last the words without timing.
public actor LyricsClient {
    public enum Result: Equatable, Sendable {
        case synced(SyncedLyrics)
        /// The words only: nobody has timed them yet.
        case plain([String])
        /// Instrumental, or no lyrics.
        case unavailable
    }

    private var cache: [String: Result] = [:]
    private let session: URLSession
    private let saved: LyricsCache?
    private let retryDelay: Duration

    /// - Parameter cacheFolder: where timed lyrics are kept between launches; nil keeps none.
    public init(session: URLSession = .shared, cacheFolder: URL? = nil, retryDelay: Duration = .seconds(2)) {
        self.session = session
        self.saved = cacheFolder.map(LyricsCache.init)
        self.retryDelay = retryDelay
    }

    /// Nil when LRCLIB cannot be reached and no copy is saved; nothing is remembered then.
    /// - Parameter preferLatin: when the best match is in another script, look for a version of
    ///   the same song written in Latin letters (LRCLIB often has both), and use it if there is one.
    public func lyrics(for track: NowPlaying, preferLatin: Bool = false) async -> Result? {
        let key = track.trackKey + (preferLatin ? "|latin" : "")
        if let cached = cache[key] { return cached }
        if let copy = saved?.read(key) {
            cache[key] = .synced(copy)
            return .synced(copy)
        }
        guard let result = await lookUp(track, preferLatin: preferLatin) else {
            return saved?.read(key, evenOld: true).map(Result.synced)
        }
        cache[key] = result
        if case .synced(let lyrics) = result { saved?.write(lyrics, for: key) }
        return result
    }

    private func lookUp(_ track: NowPlaying, preferLatin: Bool) async -> Result? {
        let terms = LyricsQuery.terms(for: track)
        var query = Self.query(terms.title, terms.artist)
        if !terms.fromVideo, !track.album.isEmpty { query.append(URLQueryItem(name: "album_name", value: track.album)) }
        if let duration = track.duration, duration > 0 { query.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded())))) }

        // Everything LRCLIB returned, so the words alone can still be used at the end.
        var seen: [[String: Any]] = []
        var found: [String: Any]?
        switch await fetch("get", query) {
        case .failure: return nil
        case .success(let object):
            if let record = object as? [String: Any] {
                if record["instrumental"] as? Bool == true { return .unavailable }
                seen.append(record)
                if LyricsQuery.isSynced(record) { found = record }
            }
        }
        // Then searches: title and artist, the same without decorations, and for a video (whose
        // channel is often a label, not the singer) the title alone.
        var searches: [[URLQueryItem]] = []
        if !terms.artist.isEmpty { searches.append(Self.query(terms.title, terms.artist)) }
        let simple = LyricsQuery.simplified(terms)
        if simple != terms, !simple.artist.isEmpty { searches.append(Self.query(simple.title, simple.artist)) }
        if terms.fromVideo { searches.append([URLQueryItem(name: "q", value: terms.title)]) }
        var failed = false
        for search in searches where found == nil {
            guard case .success(let object) = await fetch("search", search) else { failed = true; continue }
            let records = (object as? [[String: Any]]) ?? []
            found = LyricsQuery.closest(records, duration: track.duration, within: terms.fromVideo ? 15 : 10)
            // A title-only search can return another song: never take its words without timing.
            if search.count == 2 { seen += records }
        }
        if preferLatin, let current = found, LyricsQuery.latinShare(current["syncedLyrics"] as? String ?? "") < 0.8 {
            let length = track.duration ?? (current["duration"] as? NSNumber)?.doubleValue
            if case .success(let object) = await fetch("search", Self.query(simple.title, simple.artist)),
               let latin = LyricsQuery.latinVersion((object as? [[String: Any]]) ?? [], duration: length) {
                found = latin
            }
        }
        if let found { return Self.result(from: found) }
        if failed { return nil } // a search broke: try again later rather than settle for less
        return LyricsQuery.plain(seen, preferLatin: preferLatin).map(Result.plain) ?? .unavailable
    }

    private static func query(_ title: String, _ artist: String) -> [URLQueryItem] {
        [URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: artist)]
    }

    /// The best lyrics in an LRCLIB record: word-timed when it has them, line-timed otherwise.
    static func result(from record: [String: Any]?) -> Result {
        guard let record, record["instrumental"] as? Bool != true else { return .unavailable }
        if record["hasWordSync"] as? Bool == true, let file = record["lyricsfile"] as? String,
           let lyrics = SyncedLyrics.lyricsFile(file) {
            return .synced(lyrics)
        }
        if let lrc = record["syncedLyrics"] as? String, let lyrics = SyncedLyrics.lrc(lrc) { return .synced(lyrics) }
        return .unavailable
    }

    private enum Fetch { case success(Any?), failure }

    /// nil object on 404 (not found); `.failure` on a network or server error, after one more try.
    private func fetch(_ endpoint: String, _ query: [URLQueryItem]) async -> Fetch {
        var components = URLComponents(string: "https://lrclib.net/api/\(endpoint)")!
        components.queryItems = query
        guard let url = components.url else { return .failure }
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("Chirkut/0.1", forHTTPHeaderField: "User-Agent")
        for attempt in 0..<2 {
            var wait = retryDelay
            if let (data, response) = try? await session.data(for: request), let http = response as? HTTPURLResponse {
                if http.statusCode == 404 { return .success(nil) }
                if http.statusCode == 200 { return .success(try? JSONSerialization.jsonObject(with: data)) }
                if http.statusCode == 429, let seconds = http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init) {
                    guard seconds <= 10 else { return .failure }
                    wait = .seconds(seconds)
                }
            }
            if attempt == 0 { try? await Task.sleep(for: wait) }
        }
        return .failure
    }
}

/// What to search LRCLIB with. Music and Spotify report clean titles; a browser reports a video's
/// title and channel ("Artist - Song (Official Video)", "Song | Film | Singer", "Artist - Topic").
public enum LyricsQuery {
    public struct Terms: Equatable, Sendable {
        public let title: String
        public let artist: String
        /// True for a browser tab, where the title is a video title.
        public let fromVideo: Bool
    }

    static let browsers: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.canary", "com.brave.Browser", "com.brave.Browser.beta",
        "com.apple.Safari", "com.apple.SafariTechnologyPreview", "org.mozilla.firefox", "com.microsoft.edgemac",
        "company.thebrowser.Browser", "com.operasoftware.Opera", "com.vivaldi.Vivaldi", "app.zen-browser.zen",
    ]

    /// Bracketed parts that describe the upload, not the song.
    private static let noise = try! NSRegularExpression(
        pattern: #"\s*[\(\[][^\)\]]*\b(official|video|audio|lyrics?|visuali[sz]er|full song|hd|4k|remaster(ed)?|mv|m/v)\b[^\)\]]*[\)\]]"#,
        options: [.caseInsensitive])

    public static func terms(for track: NowPlaying) -> Terms {
        terms(title: track.title, artist: track.artist, fromVideo: browsers.contains(track.bundleID))
    }

    public static func terms(title: String, artist: String, fromVideo: Bool) -> Terms {
        var title = strip(title)
        var artist = artist
        for suffix in [" - Topic", "VEVO", " Official"] where artist.hasSuffix(suffix) {
            artist = String(artist.dropLast(suffix.count))
        }
        if fromVideo {
            for suffix in [" - YouTube", " - YouTube Music"] where title.hasSuffix(suffix) {
                title = String(title.dropLast(suffix.count))
            }
            if let bar = title.range(of: " | ") { title = String(title[..<bar.lowerBound]) }
            for dash in [" - ", " – ", " — "] {
                guard let range = title.range(of: dash) else { continue }
                artist = String(title[..<range.lowerBound])
                title = String(title[range.upperBound...])
                break
            }
            title = strip(title)
        }
        return Terms(title: tidy(title), artist: tidy(artist), fromVideo: fromVideo)
    }

    static func isSynced(_ record: [String: Any]) -> Bool {
        (record["syncedLyrics"] as? String)?.isEmpty == false || record["hasWordSync"] as? Bool == true
    }

    /// The synced result nearest in length to `duration`, at most `within` seconds off: another
    /// cut of the song would run out of step. The first one when the duration is unknown.
    static func closest(_ records: [[String: Any]], duration: Double?, within: Double = 15) -> [String: Any]? {
        let synced = records.filter(isSynced)
        guard let duration, duration > 0 else { return synced.first }
        func distance(_ record: [String: Any]) -> Double {
            (record["duration"] as? NSNumber).map { abs($0.doubleValue - duration) } ?? .infinity
        }
        return synced.min { distance($0) < distance($1) }.flatMap { distance($0) <= within ? $0 : nil }
    }

    /// The words of the first result that has any, timed or not; Latin letters first when preferred.
    static func plain(_ records: [[String: Any]], preferLatin: Bool) -> [String]? {
        let texts = records.compactMap { $0["plainLyrics"] as? String }
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let text = (preferLatin ? texts.first { latinShare($0) >= 0.8 } : nil) ?? texts.first
        return text?.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Title parts streaming services add: `(From "Film")`, `- Remastered 2011`, `(feat. X)`, `| Show`.
    private static let decoration = try! NSRegularExpression(
        pattern: #"\s*[\(\[]\s*(from|feat\.?|ft\.?|with)\b[^\)\]]*[\)\]]|\s+-\s+(from\b|.*\b(remaster(ed)?|version|edit|mix|live|lofi|lo-fi)\b).*$|\s+\|.*$"#,
        options: [.caseInsensitive])

    /// The bare title and the first artist, for a wider search.
    static func simplified(_ terms: Terms) -> Terms {
        let title = tidy(decoration.stringByReplacingMatches(in: terms.title, range: NSRange(terms.title.startIndex..., in: terms.title), withTemplate: ""))
        let artist = terms.artist.components(separatedBy: CharacterSet(charactersIn: ",&;")).first.map(tidy) ?? ""
        return Terms(title: title.isEmpty ? terms.title : title, artist: artist.isEmpty ? terms.artist : artist, fromVideo: terms.fromVideo)
    }

    /// The share of a text's letters that are Latin, 0…1 (timestamps and punctuation ignored).
    public static func latinShare(_ text: String) -> Double {
        var letters = 0, latin = 0
        for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
            letters += 1
            if scalar.value < 0x250 || (0x1E00...0x1EFF).contains(scalar.value) { latin += 1 }
        }
        return letters == 0 ? 0 : Double(latin) / Double(letters)
    }

    /// The first synced version written in Latin letters whose length is within 10 s of `duration`.
    static func latinVersion(_ records: [[String: Any]], duration: Double?) -> [String: Any]? {
        records.first { record in
            guard let synced = record["syncedLyrics"] as? String, !synced.isEmpty, latinShare(synced) >= 0.8 else { return false }
            guard let duration, let length = (record["duration"] as? NSNumber)?.doubleValue else { return true }
            return abs(length - duration) <= 10
        }
    }

    private static func strip(_ text: String) -> String {
        noise.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
    }

    private static func tidy(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
