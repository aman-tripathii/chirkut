import Foundation

/// A media app Chirkut can read and control through its public AppleScript dictionary.
public enum MediaPlayer: String, CaseIterable, Sendable {
    case music
    case spotify

    public var bundleID: String {
        switch self {
        case .music: "com.apple.Music"
        case .spotify: "com.spotify.client"
        }
    }

    public var displayName: String {
        switch self {
        case .music: "Music"
        case .spotify: "Spotify"
        }
    }

    /// Prints `state|||title|||artist|||album|||position|||duration`, or `stopped` when nothing is
    /// loaded. Fields are joined with `|||` because titles can contain any single punctuation.
    var stateScript: String {
        let app = self == .music ? "Music" : "Spotify"
        // Music reports duration in seconds, Spotify in milliseconds; normalised in the parser.
        return """
        tell application "\(app)"
            if player state is stopped then return "stopped"
            set t to current track
            return (player state as text) & "|||" & (name of t) & "|||" & (artist of t) & "|||" & (album of t) & "|||" & (player position as text) & "|||" & (duration of t as text)
        end tell
        """
    }

    func commandScript(_ command: MediaCommand) -> String {
        let app = self == .music ? "Music" : "Spotify"
        let verb: String
        switch command {
        case .playPause: verb = "playpause"
        case .next: verb = "next track"
        case .previous: verb = "previous track"
        }
        return "tell application \"\(app)\" to \(verb)"
    }
}

public enum MediaCommand: String, Sendable {
    case playPause
    case next
    case previous
}

/// What is playing right now.
public struct NowPlaying: Equatable, Sendable {
    public let player: MediaPlayer
    public let title: String
    public let artist: String
    public let album: String
    public let isPlaying: Bool
    /// Seconds.
    public let position: Double?
    /// Seconds.
    public let duration: Double?

    public init(
        player: MediaPlayer, title: String, artist: String, album: String,
        isPlaying: Bool, position: Double?, duration: Double?
    ) {
        self.player = player
        self.title = title
        self.artist = artist
        self.album = album
        self.isPlaying = isPlaying
        self.position = position
        self.duration = duration
    }

    /// Parses the output of `MediaPlayer.stateScript`. Nil for "stopped" or anything malformed.
    public static func parse(_ output: String, player: MediaPlayer) -> NowPlaying? {
        let fields = output.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "|||")
        guard fields.count == 6 else { return nil }
        let state = fields[0].lowercased()
        guard state == "playing" || state == "paused" else { return nil }
        let title = fields[1].trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }

        var duration = number(fields[5])
        if player == .spotify, let ms = duration { duration = ms / 1000 }
        return NowPlaying(
            player: player, title: title, artist: fields[2], album: fields[3],
            isPlaying: state == "playing", position: number(fields[4]), duration: duration
        )
    }

    /// AppleScript formats reals with the user's decimal separator ("12,5" in many locales).
    private static func number(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }

    /// Which of several players to show: a playing one beats a paused one; otherwise the first.
    public static func choose(_ candidates: [NowPlaying]) -> NowPlaying? {
        candidates.first(where: \.isPlaying) ?? candidates.first
    }
}
