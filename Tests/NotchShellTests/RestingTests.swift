import CoreGraphics
import Foundation
import Testing
@testable import NotchShell

/// "When closed, show" (Auto, Agents, Music, Both) and closing on a click outside.
@Suite("Resting choice and outside clicks")
@MainActor
struct RestingTests {
    private func controller(agents: Bool, music: Bool, _ choice: IslandAppearance.Resting) -> NotchController {
        let controller = NotchController()
        var appearance = IslandAppearance()
        appearance.resting = choice
        appearance.lyricPlace = .under
        controller.state.appearance = appearance
        if agents { controller.setItems([IslandItem(id: "a", title: "a", detail: nil, status: .working, since: Date())]) }
        if music { controller.setMedia(IslandMedia(title: "Song", subtitle: "A", isPlaying: true, appBundleID: nil)) }
        return controller
    }

    @Test("Auto prefers agents, then music")
    func automatic() {
        #expect(controller(agents: true, music: true, .automatic).state.restingContent == .agents)
        #expect(controller(agents: false, music: true, .automatic).state.restingContent == .music)
        #expect(controller(agents: false, music: false, .automatic).state.restingContent == .none)
    }

    @Test("Agents-only and Music-only never show the other")
    func only() {
        #expect(controller(agents: false, music: true, .agents).state.restingContent == .none)
        #expect(controller(agents: true, music: false, .music).state.restingContent == .none)
        #expect(controller(agents: true, music: true, .music).state.restingContent == .music)
    }

    @Test("Both shows agents and music side by side, wider; with one of them it shows that one")
    func both() {
        let together = controller(agents: true, music: true, .both)
        #expect(together.state.restingContent == .both)
        let single = controller(agents: true, music: false, .both)
        #expect(single.state.restingContent == .agents)
        #expect(together.state.islandSize.width > single.state.islandSize.width)
    }

    @Test("Both shows the lyric line too, as wide as Music's and one line taller")
    func bothLyrics() {
        let both = controller(agents: true, music: true, .both)
        let plain = both.state.islandSize
        both.setLyrics(IslandLyrics(title: "Song", status: .found, lines: [.init(text: "la", start: 0, end: nil)]))
        #expect(both.state.showsLyricStrip)
        #expect(both.state.islandSize.height == plain.height + NotchLayout.lyricStripHeight)
        let music = controller(agents: false, music: true, .music)
        music.setLyrics(IslandLyrics(title: "Song", status: .found, lines: [.init(text: "la", start: 0, end: nil)]))
        #expect(both.state.islandSize.width == music.state.islandSize.width)
    }

    @Test("A click outside closes the open island at once, unless something holds it")
    func outside() {
        let controller = NotchController()
        controller.toggleOpen()
        #expect(controller.state.mode == .expanded)
        controller.clickedOutside()
        #expect(controller.state.mode == .resting)

        controller.setHoldOpen(true)
        controller.clickedOutside()
        #expect(controller.state.mode == .expanded, "the prompter or the widget editor keeps it open")
        controller.setHoldOpen(false)
    }

    @Test("The closed width setting narrows every closed layout; opening is unaffected")
    func closedWidth() {
        let lyrics = IslandLyrics(title: "Song", status: .found, lines: [.init(text: "la", start: 0, end: nil)])
        for (agents, music, withLyrics) in [(true, false, false), (true, true, false), (true, true, true), (false, true, true)] {
            let controller = controller(agents: agents, music: music, .both)
            if withLyrics { controller.setLyrics(lyrics) }
            controller.state.appearance.closedWidth = 0
            let snug = controller.state.islandSize
            controller.state.appearance.closedWidth = 1
            #expect(controller.state.islandSize.width > snug.width)
            #expect(controller.state.islandSize.height == snug.height)
        }
    }

    @Test("Settings saved before the closed width existed get the default")
    func closedWidthDecodes() throws {
        let old = try JSONDecoder().decode(IslandAppearance.self, from: Data(#"{"cornerRadius":32}"#.utf8))
        #expect(old.closedWidth == IslandAppearance().closedWidth)
    }
}
