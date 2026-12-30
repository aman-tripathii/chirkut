import Foundation
import Testing
@testable import MediaKit

@Suite("System Now Playing")
struct SystemNowPlayingTests {
    static func name(_ id: String) -> String { id == "com.google.Chrome" ? "Google Chrome" : id }

    @Test("Parses a browser tab and advances the position to now")
    func browser() throws {
        let record: [String: Any] = [
            "bundleIdentifier": "com.google.Chrome.helper", "parentApplicationBundleIdentifier": "com.google.Chrome",
            "title": "Kesariya", "artist": "Sony Music India", "playing": true, "elapsedTime": 10.0,
            "duration": 268.0, "playbackRate": 1.0, "timestamp": "2026-12-04T08:39:48Z",
        ]
        let now = try #require(SystemNowPlaying.date("2026-12-04T08:39:53Z"))
        let track = try #require(SystemNowPlaying.parse(record, now: now, appName: Self.name))
        #expect(track.bundleID == "com.google.Chrome")
        #expect(track.appName == "Google Chrome")
        #expect(track.player == nil)
        #expect(track.isPlaying)
        #expect(track.position == 15)
        #expect(track.duration == 268)
    }

    @Test("A paused track keeps its position")
    func paused() throws {
        let record: [String: Any] = ["bundleIdentifier": "org.videolan.vlc", "title": "Song", "playing": false,
                                     "elapsedTime": 42.0, "timestamp": "2026-12-04T08:00:00Z"]
        let track = try #require(SystemNowPlaying.parse(record, now: Date(), appName: Self.name))
        #expect(track.position == 42)
        #expect(!track.isPlaying)
    }

    @Test("Spotify through the system record is still the Spotify player")
    func spotify() throws {
        let record: [String: Any] = ["bundleIdentifier": "com.spotify.client", "title": "Nirvana Shatakam", "playing": true]
        let track = try #require(SystemNowPlaying.parse(record, appName: Self.name))
        #expect(track.player == .spotify)
    }

    @Test("Nothing playing, or no title, is nil")
    func empty() {
        let none: [String: Any] = [:]
        let untitled: [String: Any] = ["bundleIdentifier": "com.apple.Safari", "title": "  ", "playing": true]
        #expect(SystemNowPlaying.parse(none, appName: Self.name) == nil)
        #expect(SystemNowPlaying.parse(untitled, appName: Self.name) == nil)
    }

    @Test("Stream lines: full snapshots only")
    func streamLines() throws {
        let full = Data(#"{"type":"data","diff":false,"payload":{"title":"A"}}"#.utf8)
        let diff = Data(#"{"type":"data","diff":true,"payload":{"title":"A"}}"#.utf8)
        let payload = try #require(SystemNowPlaying.streamPayload(full))
        #expect(payload["title"] as? String == "A")
        #expect(SystemNowPlaying.streamPayload(diff) == nil)
        #expect(SystemNowPlaying.streamPayload(Data("garbage".utf8)) == nil)
    }

    @Test("Orphans: only this app's stream adapters adopted by launchd")
    func orphans() {
        let script = "/Apps/Chirkut.app/Contents/Resources/MediaRemote/mediaremote-adapter.pl"
        let ps = """
          73792     1 /usr/bin/perl \(script) /x/MediaRemoteAdapter.framework stream --no-diff
          97969 98199 /usr/bin/perl \(script) /x/MediaRemoteAdapter.framework stream --no-diff
          50000     1 /usr/bin/perl /other/mediaremote-adapter.pl /y stream
          50001     1 /usr/bin/perl \(script) /x/MediaRemoteAdapter.framework get
        """
        #expect(SystemMediaStream.orphans(in: ps, script: script) == [73792])
    }

    @Test("Lines are split across chunks")
    func splitter() {
        let splitter = LineSplitter()
        #expect(splitter.feed(Data("ab".utf8)).isEmpty)
        let lines = splitter.feed(Data("c\nde\n\nf".utf8)).map { String(decoding: $0, as: UTF8.self) }
        #expect(lines == ["abc", "de"])
    }

    @Test("Merge: AppleScript wins for the same app; a playing player beats a paused tab")
    func merge() {
        let chrome = NowPlaying(bundleID: "com.google.Chrome", appName: "Chrome", title: "Video", artist: "", album: "",
                                isPlaying: true, position: nil, duration: nil)
        let pausedChrome = NowPlaying(bundleID: "com.google.Chrome", appName: "Chrome", title: "Video", artist: "", album: "",
                                      isPlaying: false, position: nil, duration: nil)
        let spotifySystem = NowPlaying(bundleID: "com.spotify.client", appName: "Spotify", title: "S", artist: "", album: "",
                                       isPlaying: true, position: nil, duration: nil)
        let spotifyScript = NowPlaying(player: .spotify, title: "S", artist: "", album: "", isPlaying: true,
                                       position: 3, duration: 200, shuffle: true)
        let pausedSpotify = NowPlaying(player: .spotify, title: "S", artist: "", album: "", isPlaying: false,
                                       position: 3, duration: 200)
        #expect(MediaController.merge(system: chrome, scripted: [pausedSpotify]) == chrome)
        #expect(MediaController.merge(system: spotifySystem, scripted: [spotifyScript]) == spotifyScript)
        #expect(MediaController.merge(system: pausedChrome, scripted: [spotifyScript]) == spotifyScript)
        #expect(MediaController.merge(system: nil, scripted: [pausedSpotify]) == pausedSpotify)
        // The other one is kept too, for the second row; never the same app twice.
        let music = NowPlaying(player: .music, title: "M", artist: "", album: "", isPlaying: true, position: nil, duration: nil)
        #expect(MediaController.pair(system: chrome, scripted: [pausedSpotify]) == (chrome, pausedSpotify))
        #expect(MediaController.pair(system: pausedChrome, scripted: [spotifyScript]) == (spotifyScript, pausedChrome))
        #expect(MediaController.pair(system: chrome, scripted: [pausedSpotify, music]) == (chrome, music))
        #expect(MediaController.pair(system: spotifySystem, scripted: [spotifyScript]).second == nil)
        #expect(MediaController.pair(system: nil, scripted: []).first == nil)
    }

    @Test("A player that does not answer is given up on; artwork data is read from osascript's text")
    func scripts() async {
        let began = Date()
        #expect(await MediaController.run("delay 20", limit: 0.5) == nil && Date().timeIntervalSince(began) < 5)
        #expect(await MediaController.run("return \"a\" & linefeed & \"b\"") == "a\nb")
        #expect(MediaController.data("«data tdta89504E47»") == Data([0x89, 0x50, 0x4E, 0x47]) && MediaController.data("no") == nil)
    }
}
