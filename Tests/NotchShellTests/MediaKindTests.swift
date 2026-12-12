import Testing
@testable import NotchShell

/// The character reacts to what plays: popcorn for a film, coffee for a podcast (2026-12-11).
@Suite("What kind of thing is playing")
struct MediaKindTests {
    @Test("Guessed from the app, the length and the title", arguments: [
        ("Kesariya", "Arijit Singh", "com.spotify.client", 268.0, MediaKind.song),
        ("The Diary Of A CEO: Episode 412", "Steven Bartlett", "com.spotify.client", 4200.0, .podcast),
        ("Huberman Lab", "Andrew Huberman", "com.apple.podcasts", 3600.0, .podcast),
        ("Inception", "", "com.apple.TV", 8880.0, .film),
        ("Stranger Things | Netflix", "", "com.google.Chrome", 3000.0, .show),
        ("Some movie", "", "com.google.Chrome", 7200.0, .film),
        ("Arijit Singh - Kesariya (Official Video)", "", "com.google.Chrome", 268.0, .song),
        ("iPhone 18 review", "", "com.apple.Safari", 600.0, .video),
        ("Something", "", "com.google.Chrome", 300.0, .unknown),
    ] as [(String, String, String, Double, MediaKind)])
    func guess(title: String, artist: String, app: String, duration: Double, kind: MediaKind) {
        #expect(MediaKind.guess(title: title, artist: artist, app: app, duration: duration) == kind)
    }

    @Test("Read from a Wikipedia article's opening")
    func article() {
        #expect(MediaKind.from(article: "Inception is a 2010 science fiction action film written and directed by Christopher Nolan.") == .film)
        #expect(MediaKind.from(article: "\"Kesariya\" is a Hindi song from the 2022 film Brahmāstra.") == .song)
        #expect(MediaKind.from(article: "Brahmāstra is a 2022 Indian film with songs by Pritam.") == .film)
        #expect(MediaKind.from(article: "Panchayat is an Indian Hindi-language comedy-drama web series.") == .show)
        #expect(MediaKind.from(article: "The Joe Rogan Experience is a podcast hosted by Joe Rogan.") == .podcast)
        #expect(MediaKind.from(article: "Pune is a city in Maharashtra.") == .unknown)
        #expect(MediaKind.film.isWatched && MediaKind.video.isWatched && !MediaKind.podcast.isWatched)
    }
}
