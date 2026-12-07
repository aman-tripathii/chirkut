import CoreGraphics
import Foundation
import Testing
@testable import NotchShell

/// docs/NOTCH-V3.md phase 4: which line is sung, how far, and when the strip shows under the notch.
@Suite("Lyrics in the island")
@MainActor
struct LyricsLayoutTests {
    private let lyrics = IslandLyrics(title: "Song", status: .found, lines: [
        .init(text: "I been tryna call", start: 10, end: 12,
              words: [.init(text: "I ", start: 10, end: 10.5), .init(text: "been ", start: 10.5, end: 11),
                      .init(text: "tryna ", start: 11, end: 11.5), .init(text: "call", start: 11.5, end: 12)]),
        .init(text: "On my own", start: 14, end: nil),
    ])

    @Test("The sung line is the last one that has started")
    func index() {
        #expect(lyrics.index(at: 5) == nil)
        #expect(lyrics.index(at: 10) == 0)
        #expect(lyrics.index(at: 13.9) == 0)
        #expect(lyrics.index(at: 99) == 1)
        #expect(IslandLyrics(title: "x", status: .loading).index(at: 10) == nil)
    }

    @Test("Word timing drives the sweep; without it the line fills over its time")
    func progress() {
        #expect(lyrics.progress(0, at: 10) == 0)
        #expect(abs(lyrics.progress(0, at: 11) - 7.0 / 17.0) < 0.001, "the first two words are sung")
        #expect(lyrics.progress(0, at: 12.5) == 1)
        let early = lyrics.progress(1, at: 14.5), later = lyrics.progress(1, at: 16)
        #expect(early > 0 && later > early && later <= 1)
    }

    @Test("Lyrics for another title are ignored; a new track drops the old ones")
    func titleGuard() {
        let controller = NotchController()
        controller.setMedia(IslandMedia(title: "Song", subtitle: "A", isPlaying: true, appBundleID: nil))
        controller.setLyrics(IslandLyrics(title: "Other", status: .found))
        #expect(controller.state.lyrics == nil)
        controller.setLyrics(lyrics)
        #expect(controller.state.lyrics == lyrics)
        controller.setMedia(IslandMedia(title: "Next", subtitle: "A", isPlaying: true, appBundleID: nil))
        #expect(controller.state.lyrics == nil)
    }

    @Test("The strip shows only while music plays with lyrics and nothing else needs the notch")
    func strip() {
        let controller = NotchController()
        controller.state.appearance.lyricPlace = .under
        controller.setMedia(IslandMedia(title: "Song", subtitle: "A", isPlaying: true, appBundleID: nil))
        controller.setLyrics(lyrics)
        #expect(controller.state.showsLyricStrip)
        let tall = controller.state.islandSize
        #expect(tall.height == NotchGeometry.pillSize.height + NotchLayout.lyricStripHeight)
        controller.state.appearance.resting = .automatic
        controller.setItems([IslandItem(id: "a", title: "a", detail: nil, status: .working, since: Date())])
        #expect(!controller.state.showsLyricStrip, "an agent takes the space")
        controller.setItems([])
        controller.setMedia(IslandMedia(title: "Song", subtitle: "A", isPlaying: false, appBundleID: nil))
        #expect(!controller.state.showsLyricStrip, "paused")
    }

    @Test("The Music tab grows by the lyric lines only when they are on")
    func musicSize() {
        let plain = NotchLayout.openSize(.init(tab: .music, hasMedia: true), restingHeight: 37, appearance: IslandAppearance())
        let with = NotchLayout.openSize(.init(tab: .music, hasMedia: true, hasLyrics: true), restingHeight: 37, appearance: IslandAppearance())
        #expect(with.height > plain.height)
    }
}
