import Foundation
import Testing
@testable import MediaKit

@Suite("Artwork")
struct ArtworkTests {
    @Test("Spotify's artwork URL is read from the seventh field")
    func spotifyURL() throws {
        let track = try #require(NowPlaying.parse(
            "playing|||Rade Rapate|||YUNG DSA|||Rade Rapate|||93.0|||166000|||https://i.scdn.co/image/ab67616d0000b273abc\n",
            player: .spotify))
        #expect(track.artworkURL?.absoluteString == "https://i.scdn.co/image/ab67616d0000b273abc")
        #expect(track.duration == 166)
    }

    @Test("Only https artwork is fetched; Music has none in the state line")
    func onlyHTTPS() throws {
        let plain = try #require(NowPlaying.parse("playing|||a|||b|||c|||1|||2|||http://example.com/x.jpg", player: .spotify))
        #expect(plain.artworkURL == nil)
        let music = try #require(NowPlaying.parse("paused|||a|||b|||c|||1|||2|||", player: .music))
        #expect(music.artworkURL == nil)
        #expect(MediaPlayer.music.artworkScript != nil && MediaPlayer.spotify.artworkScript == nil)
    }

    @Test("The track key changes with the track, not with the position")
    func trackKey() throws {
        let a = try #require(NowPlaying.parse("playing|||a|||b|||c|||1|||200|||", player: .music))
        let later = try #require(NowPlaying.parse("playing|||a|||b|||c|||50|||200|||", player: .music))
        let next = try #require(NowPlaying.parse("playing|||d|||b|||c|||1|||200|||", player: .music))
        #expect(a.trackKey == later.trackKey)
        #expect(a.trackKey != next.trackKey)
    }
}
