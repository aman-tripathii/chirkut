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
    public func current() async -> NowPlaying? { await both().first }

    /// The track to show, and another player's, if two have something on: a video in the browser over Spotify.
    public func both() async -> (first: NowPlaying?, second: NowPlaying?) {
        var scripted: [NowPlaying] = []
        for player in runningPlayers() {
            if let output = await Self.run(player.stateScript), let track = NowPlaying.parse(output, player: player) { scripted.append(track) }
        }
        guard let system, system.isAvailable else { return Self.pair(system: nil, scripted: scripted) }
        return Self.pair(system: system.current(), scripted: scripted)
    }

    nonisolated static func pair(system: NowPlaying?, scripted: [NowPlaying]) -> (first: NowPlaying?, second: NowPlaying?) {
        guard let first = merge(system: system, scripted: scripted) else { return (nil, nil) }
        return (first, NowPlaying.choose((scripted + [system].compactMap { $0 }).filter { $0.bundleID != first.bundleID }))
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
            guard let data = await Self.run(script).flatMap(Self.data) else { return nil }
            return NSImage(data: data) == nil ? nil : data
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
    public func send(_ command: MediaCommand, for track: NowPlaying) async {
        if let player = track.player, isRunning(player) {
            _ = await Self.run(player.commandScript(command))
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

    /// Starts a player that is not playing, opening it when needed; it goes on where it was. False
    /// when it is not installed or did not start. Cannot choose a song: that needs the player's own account.
    public func start(_ player: MediaPlayer) async -> Bool {
        guard Self.isInstalled(player) else { return false }
        return await Self.run("tell application id \"\(player.bundleID)\" to play", limit: 20) != nil
    }

    public static func isInstalled(_ player: MediaPlayer) -> Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: player.bundleID) != nil }

    /// Moves `track` to `seconds` from its start.
    public func seek(to seconds: Double, in track: NowPlaying) {
        if let player = track.player, isRunning(player) {
            Task { _ = await Self.run(player.seekScript(to: seconds)) }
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

    /// Runs a script in its own process; nil on any error (including "not authorised") or when the
    /// player does not answer in time. Never in the app: a player that hangs, or macOS's permission
    /// question waiting behind a locked screen, froze all of Chirkut (2026-12-08).
    /// Turns Spotify and Music down to `fraction` of their own volume, or back to what they were
    /// (`fraction` nil). Only these two can be set from outside; other apps are left as they are.
    public func dim(to fraction: Double?) async {
        if let fraction {
            for app in ["Spotify", "Music"] {
                let script = "if application \"\(app)\" is running then tell application \"\(app)\" to get sound volume"
                guard let reply = await Self.run(script, limit: 2), let volume = Int(reply.trimmingCharacters(in: .whitespacesAndNewlines)) else { continue }
                dimmed[app] = volume
                _ = await Self.run("tell application \"\(app)\" to set sound volume to \(Int(Double(volume) * fraction))", limit: 2)
            }
        } else {
            for (app, volume) in dimmed { _ = await Self.run("if application \"\(app)\" is running then tell application \"\(app)\" to set sound volume to \(volume)", limit: 2) }
            dimmed = [:]
        }
    }
    private var dimmed: [String: Int] = [:]

    nonisolated static func run(_ source: String, limit: Double = 8) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process(), output = Pipe()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-e", source]
                process.standardOutput = output
                process.standardError = FileHandle.nullDevice
                process.standardInput = FileHandle.nullDevice
                do { try process.run() } catch { return continuation.resume(returning: nil) }
                let timer = DispatchWorkItem { process.terminate() }
                DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: timer)
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                timer.cancel()
                guard process.terminationStatus == 0 else { return continuation.resume(returning: nil) }
                var text = String(decoding: data, as: UTF8.self)
                if text.hasSuffix("\n") { text.removeLast() }
                continuation.resume(returning: text)
            }
        }
    }

    /// Raw data as osascript prints it: «data tdta89504E47…».
    nonisolated static func data(_ printed: String) -> Data? {
        guard printed.hasPrefix("«data "), printed.hasSuffix("»") else { return nil }
        let hex = Array(printed.dropFirst(10).dropLast().utf8)
        guard !hex.isEmpty, hex.count % 2 == 0 else { return nil }
        func value(_ c: UInt8) -> UInt8? { Character(UnicodeScalar(c)).hexDigitValue.map(UInt8.init) }
        var bytes = Data(capacity: hex.count / 2)
        for index in stride(from: 0, to: hex.count, by: 2) {
            guard let high = value(hex[index]), let low = value(hex[index + 1]) else { return nil }
            bytes.append(high << 4 | low)
        }
        return bytes
    }
}
