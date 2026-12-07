import AppKit
import Foundation

/// Reads and controls what is playing: any app through macOS's Now Playing record (the
/// `SystemMediaStream`, when bundled), and Music and Spotify through their public AppleScript
/// dictionaries, which also give shuffle and the Spotify artwork URL.
///
/// AppleScript never launches an app: a player is only asked anything while it is already running (an
/// AppleScript `tell` would otherwise open it). macOS asks the user once per player for
/// Automation permission; a refusal simply means that player is never shown.
@MainActor
public final class MediaController {
    public let system: SystemMediaStream?

    public init(system: SystemMediaStream? = nil) { self.system = system }

    /// The track to show, or nil when nothing is playing or loaded anywhere.
    public func current() -> NowPlaying? {
        let scripted = runningPlayers().compactMap { player -> NowPlaying? in
            guard let output = run(player.stateScript) else { return nil }
            return NowPlaying.parse(output, player: player)
        }
        guard let system, system.isAvailable else { return NowPlaying.choose(scripted) }
        return Self.merge(system: system.current(), scripted: scripted)
    }

    /// Which track to show: the system's Now Playing app, read through AppleScript instead when it
    /// is Music or Spotify (richer: shuffle, artwork URL); a playing player beats a paused one.
    nonisolated static func merge(system: NowPlaying?, scripted: [NowPlaying]) -> NowPlaying? {
        guard let system else { return NowPlaying.choose(scripted) }
        if let same = scripted.first(where: { $0.bundleID == system.bundleID }) { return same }
        if !system.isPlaying, let playing = scripted.first(where: \.isPlaying) { return playing }
        return system
    }

    /// The track's artwork as image data: Music's via AppleScript, Spotify's from its https URL.
    /// Call once per track (`trackKey`); the Spotify download runs off the main thread.
    public func artwork(for track: NowPlaying) async -> Data? {
        guard let player = track.player else { return await system?.artwork() }
        if let script = player.artworkScript, isRunning(player) {
            var error: NSDictionary?
            guard let result = NSAppleScript(source: script)?.executeAndReturnError(&error), error == nil else { return nil }
            let data = result.data
            return data.isEmpty || NSImage(data: data) == nil ? nil : data
        }
        guard let url = track.artworkURL else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.cachePolicy = .returnCacheDataElseLoad
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count < 4 << 20,
              NSImage(data: data) != nil else { return nil }
        return data
    }

    /// Sends a command to the app playing `track`: AppleScript for Music and Spotify, the system
    /// Now Playing record for everything else.
    public func send(_ command: MediaCommand, for track: NowPlaying) {
        if let player = track.player, isRunning(player) {
            _ = run(player.commandScript(command))
            return
        }
        switch command {
        case .playPause: system?.send(.togglePlayPause)
        case .next: system?.send(.next)
        case .previous: system?.send(.previous)
        case .toggleShuffle: break
        case .open:
            NSRunningApplication.runningApplications(withBundleIdentifier: track.bundleID).first?.activate()
        }
    }

    /// Moves `track` to `seconds` from its start.
    public func seek(to seconds: Double, in track: NowPlaying) {
        if let player = track.player, isRunning(player) {
            // Not through `run`: every position is a new script, and its cache would keep them all.
            var error: NSDictionary?
            NSAppleScript(source: player.seekScript(to: seconds))?.executeAndReturnError(&error)
        } else {
            system?.seek(to: seconds)
        }
    }

    private func runningPlayers() -> [MediaPlayer] {
        MediaPlayer.allCases.filter(isRunning)
    }

    private func isRunning(_ player: MediaPlayer) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: player.bundleID).isEmpty
    }

    /// Compiled scripts by source: compiling is most of an AppleScript call's cost, and the
    /// state query runs on every refresh.
    private var compiled: [String: NSAppleScript] = [:]

    /// Runs a script; nil on any error (including "not authorised").
    private func run(_ source: String) -> String? {
        var error: NSDictionary?
        let script: NSAppleScript
        if let cached = compiled[source] {
            script = cached
        } else {
            guard let fresh = NSAppleScript(source: source) else { return nil }
            fresh.compileAndReturnError(&error)
            guard error == nil else { return nil }
            compiled[source] = fresh
            script = fresh
        }
        let result = script.executeAndReturnError(&error)
        guard error == nil else { return nil }
        return result.stringValue ?? ""
    }
}
