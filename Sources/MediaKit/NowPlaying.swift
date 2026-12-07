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

    /// Prints `state|||title|||artist|||album|||position|||duration|||artworkURL|||shuffle`, or `stopped`
    /// when nothing is loaded. Fields are joined with `|||` because titles can contain any single
    /// punctuation. Only Spotify has an artwork URL (`artwork url`); Music's artwork is raw data,
    /// read separately once per track (`artworkScript`).
    var stateScript: String {
        let app = self == .music ? "Music" : "Spotify"
        let artwork = self == .spotify ? "(artwork url of t)" : "\"\""
        let shuffle = self == .spotify ? "(shuffling as text)" : "(shuffle enabled as text)"
        // Music reports duration in seconds, Spotify in milliseconds; normalised in the parser.
        return """
        tell application "\(app)"
            if player state is stopped then return "stopped"
            set t to current track
            return (player state as text) & "|||" & (name of t) & "|||" & (artist of t) & "|||" & (album of t) & "|||" & (player position as text) & "|||" & (duration of t as text) & "|||" & \(artwork) & "|||" & \(shuffle)
        end tell
        """
    }

    /// Music only: the current track's first artwork as image data.
    var artworkScript: String? {
        guard self == .music else { return nil }
        return """
        tell application "Music"
            if player state is stopped then return missing value
            tell current track to if (count of artworks) > 0 then return data of artwork 1
        end tell
        """
    }

    func seekScript(to seconds: Double) -> String {
        // Interpolated, so always a decimal point whatever the user's locale.
        "tell application \"\(displayName)\" to set player position to \((max(0, seconds) * 10).rounded() / 10)"
    }

    func commandScript(_ command: MediaCommand) -> String {
        let app = self == .music ? "Music" : "Spotify"
        let verb: String
        switch command {
        case .playPause: verb = "playpause"
        case .next: verb = "next track"
        case .previous: verb = "previous track"
        case .toggleShuffle:
            verb = self == .spotify ? "set shuffling to not shuffling" : "set shuffle enabled to not shuffle enabled"
        case .open: verb = "activate"
        }
        return "tell application \"\(app)\" to \(verb)"
    }
}

public enum MediaCommand: String, Sendable {
    case playPause
    case next
    case previous
    case toggleShuffle
    /// Brings the player to the front.
    case open
}

/// What is playing right now.
public struct NowPlaying: Equatable, Sendable {
    /// The AppleScript player, when the track came from Music or Spotify (or is playing in one).
    public let player: MediaPlayer?
    /// The app that plays it: a player, a browser, or any app macOS lists as Now Playing.
    public let bundleID: String
    /// The app's name, for the subtitle.
    public let appName: String
    public let title: String
    public let artist: String
    public let album: String
    public let isPlaying: Bool
    /// Seconds.
    public let position: Double?
    /// Seconds.
    public let duration: Double?
    /// Spotify's album art (https); nil for Music, whose art is read as data.
    public let artworkURL: URL?
    /// Whether shuffle is on, when the player reports it.
    public let shuffle: Bool?

    /// Identifies the track, so artwork is fetched once per track, not on every poll.
    public var trackKey: String { "\(bundleID)|\(title)|\(artist)|\(album)" }

    public init(
        player: MediaPlayer, title: String, artist: String, album: String,
        isPlaying: Bool, position: Double?, duration: Double?, artworkURL: URL? = nil, shuffle: Bool? = nil
    ) {
        self.init(bundleID: player.bundleID, appName: player.displayName, title: title, artist: artist, album: album,
                  isPlaying: isPlaying, position: position, duration: duration, artworkURL: artworkURL, shuffle: shuffle)
    }

    public init(
        bundleID: String, appName: String, title: String, artist: String, album: String,
        isPlaying: Bool, position: Double?, duration: Double?, artworkURL: URL? = nil, shuffle: Bool? = nil
    ) {
        self.player = MediaPlayer.allCases.first { $0.bundleID == bundleID }
        self.bundleID = bundleID
        self.appName = appName
        self.artworkURL = artworkURL
        self.shuffle = shuffle
        self.title = title
        self.artist = artist
        self.album = album
        self.isPlaying = isPlaying
        self.position = position
        self.duration = duration
    }

    /// The same track at another position, shown at once after a seek.
    public func moved(to seconds: Double) -> NowPlaying {
        NowPlaying(bundleID: bundleID, appName: appName, title: title, artist: artist, album: album, isPlaying: isPlaying,
                   position: seconds, duration: duration, artworkURL: artworkURL, shuffle: shuffle)
    }

    /// Parses the output of `MediaPlayer.stateScript`. Nil for "stopped" or anything malformed.
    public static func parse(_ output: String, player: MediaPlayer) -> NowPlaying? {
        let fields = output.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "|||")
        guard (6...8).contains(fields.count) else { return nil }
        let state = fields[0].lowercased()
        guard state == "playing" || state == "paused" else { return nil }
        let title = fields[1].trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }

        var duration = number(fields[5])
        if player == .spotify, let ms = duration { duration = ms / 1000 }
        let artwork = fields.count >= 7 ? URL(string: fields[6].trimmingCharacters(in: .whitespaces)) : nil
        let shuffleText = fields.count == 8 ? fields[7].trimmingCharacters(in: .whitespacesAndNewlines).lowercased() : ""
        let shuffle: Bool? = shuffleText == "true" ? true : shuffleText == "false" ? false : nil
        return NowPlaying(
            player: player, title: title, artist: fields[2], album: fields[3],
            isPlaying: state == "playing", position: number(fields[4]), duration: duration,
            artworkURL: artwork?.scheme == "https" ? artwork : nil, shuffle: shuffle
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
