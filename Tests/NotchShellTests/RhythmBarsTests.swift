import CoreGraphics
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

    /// Lines every `gap` seconds with `words` words each, a minute of singing.
    private func song(words: Int, gap: Double, count: Int = 30) -> IslandLyrics {
        let text = Array(repeating: "la", count: words).joined(separator: " ")
        return IslandLyrics(title: "t", status: .found, lines: (0..<count).map { .init(text: text, start: Double($0) * gap, end: nil) })
    }

    @Test("Dense lyrics make a faster pace than sparse ones, within range")
    func lyricPace() throws {
        let ballad = try #require(song(words: 4, gap: 4).tempo)   // 1 word a second
        let pop = try #require(song(words: 8, gap: 4).tempo)      // 2
        let rap = try #require(song(words: 16, gap: 4).tempo)     // 4
        #expect(ballad < pop && pop < rap)
        #expect(ballad == 0.75 && rap == 1.35)
        // A faster pace means shorter beats, bar for bar, with the same pattern.
        let slow = RhythmBars.beats(seed: "s", tempo: ballad), fast = RhythmBars.beats(seed: "s", tempo: rap)
        for (a, b) in zip(slow, fast) { #expect(b.period < a.period && a.low == b.low) }
        // No lyrics tempo leaves the song's own (pinned) rhythm untouched.
        #expect(RhythmBars.beats(seed: "IYKYK|Jxggi|151", tempo: nil)[0].period == Self.pinned)
    }

    @Test("No pace from plain lyrics, too few lines, or a song that is mostly a break")
    func lyricPaceUnknown() {
        #expect(IslandLyrics(title: "t", status: .plain, lines: song(words: 8, gap: 4).lines).tempo == nil)
        #expect(song(words: 8, gap: 4, count: 5).tempo == nil)
        // Lines 30 s apart are breaks, not singing.
        #expect(song(words: 8, gap: 30).tempo == nil)
        // A long solo in the middle does not slow the song down.
        var lines = song(words: 8, gap: 4).lines
        lines = lines.enumerated().map { .init(text: $0.element.text, start: $0.element.start + ($0.offset >= 15 ? 60 : 0), end: nil) }
        #expect(IslandLyrics(title: "t", status: .found, lines: lines).tempo == song(words: 8, gap: 4).tempo)
    }

    static let pinned = 0.37842990194467535
}

/// The bars stretched to about three times their slot after a song change or unlocking (seen
/// 2026-12-10): each redraw set a frame on a bar that was still shrunk from the last one.
@Suite("Rhythm bars, redrawn")
@MainActor
struct RhythmBarsRedrawTests {
    @Test("However often they are redrawn, the bars stay the height of their slot")
    func stayInSlot() {
        let view = RhythmBars.BarsView()
        view.frame = CGRect(x: 0, y: 0, width: 26, height: 14)
        view.show(moving: true, playing: true, seed: "first song", tempo: nil)
        view.layout()
        // A new song, paused, playing again, and a fresh layout after unlocking.
        view.show(moving: true, playing: true, seed: "second song", tempo: nil)
        view.show(moving: false, playing: false, seed: "second song", tempo: nil)
        view.show(moving: true, playing: true, seed: "second song", tempo: 1.2)
        view.layout()
        view.layout()
        for bar in view.barBounds { #expect(abs(bar.height - 14) < 0.01, "bar height \(bar.height)") }
    }
}
