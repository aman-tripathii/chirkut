import Foundation
import Testing
@testable import MediaKit

@Suite("NowPlaying")
struct NowPlayingTests {
    @Test("Parses a playing Music track")
    func music() throws {
        let track = try #require(NowPlaying.parse(
            "playing|||Teri Deewani|||Kailash Kher|||Kailasa|||12.5|||241.0\n", player: .music
        ))
        #expect(track.title == "Teri Deewani")
        #expect(track.artist == "Kailash Kher")
        #expect(track.isPlaying)
        #expect(track.position == 12.5)
        #expect(track.duration == 241)
    }

    @Test("Spotify durations arrive in milliseconds")
    func spotify() throws {
        let track = try #require(NowPlaying.parse("paused|||Song|||Artist|||Album|||3|||200000", player: .spotify))
        #expect(!track.isPlaying)
        #expect(track.duration == 200)
    }

    @Test("Comma decimal separators are understood")
    func commaDecimals() throws {
        let track = try #require(NowPlaying.parse("playing|||A|||B|||C|||12,5|||241,0", player: .music))
        #expect(track.position == 12.5)
    }

    @Test("Titles may contain single pipes")
    func pipes() throws {
        let track = try #require(NowPlaying.parse("playing|||A | B|||C|||D|||0|||1", player: .music))
        #expect(track.title == "A | B")
    }

    static let invalid: [String] = [
        "stopped", "", "playing|||Only|||Three", "fast forwarding|||A|||B|||C|||1|||2", "playing||| |||B|||C|||1|||2",
    ]

    @Test("Stopped or malformed output shows nothing", arguments: invalid)
    func rejects(_ output: String) {
        #expect(NowPlaying.parse(output, player: .music) == nil)
    }

    @Test("A playing player beats a paused one")
    func choose() {
        let paused = NowPlaying(player: .music, title: "a", artist: "", album: "", isPlaying: false, position: nil, duration: nil)
        let playing = NowPlaying(player: .spotify, title: "b", artist: "", album: "", isPlaying: true, position: nil, duration: nil)
        #expect(NowPlaying.choose([paused, playing]) == playing)
        #expect(NowPlaying.choose([paused]) == paused)
        #expect(NowPlaying.choose([]) == nil)
    }

    @Test("Commands use each player's dictionary verbs")
    func commands() {
        #expect(MediaPlayer.music.commandScript(.playPause) == "tell application \"Music\" to playpause")
        #expect(MediaPlayer.spotify.commandScript(.next) == "tell application \"Spotify\" to next track")
    }
}
