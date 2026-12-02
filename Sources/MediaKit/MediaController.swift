import AppKit
import Foundation

/// Reads and controls Music and Spotify through their public AppleScript dictionaries.
///
/// Never launches an app: a player is only asked anything while it is already running (an
/// AppleScript `tell` would otherwise open it). macOS asks the user once per player for
/// Automation permission; a refusal simply means that player is never shown.
@MainActor
public final class MediaController {
    public init() {}

    /// The track to show, or nil when no supported player is running or nothing is loaded.
    public func current() -> NowPlaying? {
        let candidates = runningPlayers().compactMap { player -> NowPlaying? in
            guard let output = run(player.stateScript) else { return nil }
            return NowPlaying.parse(output, player: player)
        }
        return NowPlaying.choose(candidates)
    }

    /// The track's artwork as image data: Music's via AppleScript, Spotify's from its https URL.
    /// Call once per track (`trackKey`); the Spotify download runs off the main thread.
    public func artwork(for track: NowPlaying) async -> Data? {
        if let script = track.player.artworkScript, isRunning(track.player) {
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

    public func send(_ command: MediaCommand, to player: MediaPlayer) {
        guard isRunning(player) else { return }
        _ = run(player.commandScript(command))
    }

    private func runningPlayers() -> [MediaPlayer] {
        MediaPlayer.allCases.filter(isRunning)
    }

    private func isRunning(_ player: MediaPlayer) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: player.bundleID).isEmpty
    }

    /// Runs a script; nil on any error (including "not authorised").
    private func run(_ source: String) -> String? {
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else { return nil }
        let result = script.executeAndReturnError(&error)
        guard error == nil else { return nil }
        return result.stringValue ?? ""
    }
}
