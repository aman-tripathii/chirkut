import Testing
@testable import NotchShell

/// The level meters' made-up rhythm: steady per song, different between songs, always in range.
@Suite("Rhythm bars")
struct RhythmBarsTests {
    @Test("The same song always moves the same, across launches")
    func stable() {
        let seed = IslandMedia(title: "IYKYK", subtitle: "Jxggi", isPlaying: true, appBundleID: nil, duration: 151).rhythmSeed
        #expect(RhythmBars.beats(seed: seed) == RhythmBars.beats(seed: seed))
        // Pinned, so a change to the hash (or a switch to Swift's per-launch Hasher) shows up here.
        let first = RhythmBars.beats(seed: "IYKYK|Jxggi|151")[0]
        #expect(abs(first.period - Self.pinned) < 1e-12, "period was \(first.period)")
    }

    @Test("Different songs move differently")
    func distinct() {
        let songs = (0..<50).map { RhythmBars.beats(seed: "song \($0)|artist") }
        #expect(Set(songs.map { $0.map(\.period) }).count == songs.count)
        // A new length alone (another version of the song) is a new rhythm too.
        let short = IslandMedia(title: "A", subtitle: "B", isPlaying: true, appBundleID: nil, duration: 200)
        let long = IslandMedia(title: "A", subtitle: "B", isPlaying: true, appBundleID: nil, duration: 260)
        #expect(RhythmBars.beats(seed: short.rhythmSeed) != RhythmBars.beats(seed: long.rhythmSeed))
    }

    @Test("Every beat stays in range: five bars, lively but never frantic, never flat")
    func bounded() {
        for index in 0..<500 {
            let beats = RhythmBars.beats(seed: "\(index)")
            #expect(beats.count == RhythmBars.count)
            for beat in beats {
                #expect(beat.period >= 0.32 / 1.25 && beat.period <= 0.56 / 0.8)
                #expect(beat.offset >= 0 && beat.offset < beat.period * 2)
                #expect(beat.low >= 0.2 && beat.low < 0.35)
            }
        }
    }

    @Test("Bars of one song share a tempo but never move in step")
    func notInStep() {
        for index in 0..<200 {
            let periods = RhythmBars.beats(seed: "\(index)").map(\.period)
            #expect(Set(periods).count == periods.count)
        }
    }

    static let pinned = 0.37842990194467535
}
