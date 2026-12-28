import CoreGraphics
import Foundation
import Testing
@testable import NotchShell

/// Settings › Appearance: stored safely, and applied to the island's sizes and type.
@Suite("Appearance")
@MainActor
struct AppearanceTests {
    @Test("Reset on the Notch page keeps what other pages own: the character and Home's widgets")
    func resetKeepsTheRest() {
        var value = IslandAppearance()
        value.theme = .black
        value.textOffset = 3
        value.lyrics = false
        value.character = true
        value.creature = true
        value.creatureSize = 140
        value.creaturePoints = true
        value.homeWidgets = [.weather]
        let reset = value.resetForNotchPage()
        #expect(reset.theme == IslandAppearance().theme && reset.textOffset == IslandAppearance().textOffset && reset.lyrics)
        #expect(reset.character && reset.creature && reset.creatureSize == 140 && reset.creaturePoints)
        #expect(reset.homeWidgets == [.weather])
    }

    @Test("Defaults are the owner's setup; what needs a permission stays off; the meter moves")
    func defaults() {
        let value = IslandAppearance()
        #expect(value.textOffset == -2 && value.closedWidth == 0 && value.resting == .both && !value.romanizeLyrics && value.lyricPlace == .under)
        #expect(value.homeWidgets == [.music, .system, .agent])
        #expect(!value.beatMeter && !value.downloads && value.animatedMeter)
        // Settings › Notch › Music as the owner set it (2026-12-10).
        #expect(value.lyrics && value.lyricsUnderNotch && value.lyricPlace == .under && !value.romanizeLyrics)
        #expect(value.meterColours)
        #expect(value.accent == .teal && value.theme == .glass && value.width == .standard)
    }

    @Test("A stored value round-trips; missing or unknown fields fall back to defaults")
    func storage() throws {
        let defaults = try #require(UserDefaults(suiteName: "chirkut-appearance-test-\(UUID().uuidString)"))
        var value = IslandAppearance()
        value.accent = .teal
        value.textOffset = 2
        value.save(defaults)
        #expect(IslandAppearance.load(defaults) == value)

        let partial = Data(#"{"theme":"black","accent":"violet-not-a-colour"}"#.utf8)
        let decoded = try JSONDecoder().decode(IslandAppearance.self, from: partial)
        #expect(decoded.theme == .black)
        #expect(decoded.accent == .teal)
        #expect(decoded.textOffset == -2)
    }

    @Test("Width scales the open island; bigger text makes it taller")
    func sizes() {
        let content = NotchLayout.Content(tab: .music, hasMedia: true)
        let standard = NotchLayout.openSize(content, restingHeight: 37, appearance: IslandAppearance())
        var wide = IslandAppearance()
        wide.width = .wide
        #expect(NotchLayout.openSize(content, restingHeight: 37, appearance: wide).width > standard.width)
        var big = IslandAppearance()
        big.textOffset = 3
        #expect(NotchLayout.openSize(content, restingHeight: 37, appearance: big).height > standard.height)
    }

    @Test("The hover delay follows the setting")
    func hover() {
        var value = IslandAppearance()
        value.hoverDelay = 400
        #expect(value.hoverDuration == .milliseconds(400))
        #expect(IslandAppearance().hoverDuration == .milliseconds(250))
    }

    @Test("Home is a wide, short tab")
    func home() {
        let size = NotchLayout.openSize(.init(tab: .home), restingHeight: 37, appearance: IslandAppearance())
        #expect(size.width > 900 && size.height < 230, "all four widgets")
    }

    @Test("Pointing before clicks is off until turned on, and a saved choice survives")
    func pointing() throws {
        #expect(!IslandAppearance().creaturePoints)
        let old = try JSONDecoder().decode(IslandAppearance.self, from: Data(#"{"creature":true}"#.utf8))
        #expect(old.creature && !old.creaturePoints)
        var on = IslandAppearance()
        on.creaturePoints = true
        let back = try JSONDecoder().decode(IslandAppearance.self, from: JSONEncoder().encode(on))
        #expect(back.creaturePoints)
    }

    @Test("A blue or pink accent saved before they were removed loads as the default, keeping the rest")
    func removedAccents() throws {
        for old in ["blue", "pink"] {
            let json = #"{"accent":"\#(old)","creatureSize":120,"lyrics":false}"#
            let look = try JSONDecoder().decode(IslandAppearance.self, from: Data(json.utf8))
            #expect(look.accent == IslandAppearance().accent)
            #expect(look.creatureSize == 120 && !look.lyrics)
        }
    }
}
