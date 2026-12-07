import Testing
@testable import MediaKit

@Suite("Seeking")
struct SeekTests {
    @Test("The script names the player and the position, never before the start")
    func script() {
        #expect(MediaPlayer.spotify.seekScript(to: 83.46) == "tell application \"Spotify\" to set player position to 83.5")
        #expect(MediaPlayer.music.seekScript(to: -4) == "tell application \"Music\" to set player position to 0.0")
    }

    @Test("A moved track keeps everything but its position")
    func moved() {
        let track = NowPlaying(player: .spotify, title: "T", artist: "A", album: "B", isPlaying: true, position: 5, duration: 200, shuffle: true)
        #expect(track.moved(to: 90) == NowPlaying(player: .spotify, title: "T", artist: "A", album: "B", isPlaying: true,
                                                  position: 90, duration: 200, shuffle: true))
    }
}
