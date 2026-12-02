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
