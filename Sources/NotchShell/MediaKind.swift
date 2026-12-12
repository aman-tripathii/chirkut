import Foundation

/// What is playing: a song, a film, a show, a podcast or a video. The character reacts to it
/// (popcorn for a film, coffee for a podcast, dancing for a song), the owner's idea, 2026-12-11.
public enum MediaKind: String, Equatable, Sendable {
    case song, film, show, podcast, video, unknown

    /// Something to watch, not only to hear.
    public var isWatched: Bool { [.film, .show, .video].contains(self) }

    /// A guess from the app, the length and the title. `unknown` when nothing points either way,
    /// so a lookup (Wikipedia) may decide.
    public static func guess(title: String, artist: String, app: String?, duration: Double?) -> MediaKind {
        let app = (app ?? "").lowercased(), words = (title + " " + artist).lowercased(), minutes = (duration ?? 0) / 60
        func has(_ list: [String]) -> Bool { list.contains { words.contains($0) } }
        if ["com.apple.podcasts", "fm.overcast", "au.com.shiftyjelly.podcasts", "com.pocketcasts"].contains(where: app.hasPrefix) { return .podcast }
        if has(["podcast", "episode", " ep. ", " ep ", "#"]) && minutes >= 10 || minutes >= 20 && has(["interview", "talk", "conversation"]) { return .podcast }
        let streaming = ["netflix", "prime video", "hotstar", "disney+", "jiocinema", "zee5", "sonyliv", "apple tv", "mubi", "hulu"]
        let watching = ["com.apple.tv", "com.colliderli.iina", "org.videolan.vlc", "com.apple.quicktimeplayerx", "com.netflix"]
        let isPlayer = watching.contains(where: app.hasPrefix), isBrowser = ["safari", "chrome", "firefox", "edge", "brave", "arc", "opera", "vivaldi", "atlas"].contains { app.contains($0) }
        if has(streaming) || isPlayer {
            return minutes >= 70 ? .film : minutes >= 18 ? .show : minutes > 0 ? (has(streaming) ? .show : .video) : .film
        }
        if ["com.spotify.client", "com.apple.music"].contains(where: app.hasPrefix) {
            return minutes >= 15 ? .podcast : .song
        }
        if has(["official video", "official music video", "lyric", "lyrics", "audio", "song", "remix", "feat.", "ft."]) { return .song }
        if isBrowser {
            if minutes >= 70 { return .film }
            if minutes >= 25 { return .show }
            if has(["trailer", "vlog", "review", "reaction", "youtube", "tutorial"]) { return .video }
        }
        return .unknown
    }

    /// From a Wikipedia article's opening: "is a 2023 Indian film", "is a song by", "is a podcast".
    /// The word that comes first decides: "a Hindi song from the 2022 film Brahmastra" is a song
    /// (film songs are most of Indian music, so "film" anywhere in the sentence would mislead).
    public static func from(article: String) -> MediaKind {
        let text = String(article.lowercased().prefix(400))
        let words: [(String, MediaKind)] = [(#"\bpodcast"#, .podcast), (#"\b(film|movie)\b"#, .film),
            (#"\b(television series|web series|tv series|sitcom|miniseries)\b"#, .show), (#"\b(song|single|track)\b"#, .song)]
        let found = words.compactMap { pattern, kind in text.range(of: pattern, options: .regularExpression).map { ($0.lowerBound, kind) } }
        return found.min { $0.0 < $1.0 }?.1 ?? .unknown
    }
}
