import Testing
@testable import MediaKit

/// The eighth field of the state line: whether shuffle is on.
@Suite("Shuffle")
struct ShuffleTests {
    @Test("Shuffle is read from the eighth field, for both players")
    func reads() {
        let music = NowPlaying.parse("playing|||A|||B|||C|||1|||200||||||true", player: .music)
        #expect(music?.shuffle == true)
        let spotify = NowPlaying.parse("paused|||A|||B|||C|||1|||200000|||https://i.scdn.co/x|||false", player: .spotify)
        #expect(spotify?.shuffle == false)
        #expect(spotify?.artworkURL?.host == "i.scdn.co")
    }

    @Test("Older seven-field lines still parse, with shuffle unknown")
    func older() {
        #expect(NowPlaying.parse("playing|||A|||B|||C|||1|||200|||", player: .music)?.shuffle == nil)
    }

    @Test("The toggle and open commands name each player's own property")
    func commands() {
        #expect(MediaPlayer.music.commandScript(.toggleShuffle).contains("shuffle enabled"))
        #expect(MediaPlayer.spotify.commandScript(.toggleShuffle).contains("shuffling"))
        #expect(MediaPlayer.spotify.commandScript(.open) == "tell application \"Spotify\" to activate")
    }
}
