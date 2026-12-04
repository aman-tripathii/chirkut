import CoreGraphics
import Foundation
import Testing
@testable import NotchShell

/// Settings › Appearance: stored safely, and applied to the island's sizes and type.
@Suite("Appearance")
@MainActor
struct AppearanceTests {
    @Test("Defaults: text one point smaller, orange accent, glass, standard width")
    func defaults() {
        let value = IslandAppearance()
        #expect(value.textOffset == -1)
        #expect(value.accent == .orange && value.theme == .glass && value.width == .standard)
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
        #expect(decoded.accent == .orange)
        #expect(decoded.textOffset == -1)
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
        #expect(size.width > 1000 && size.height < 230, "all four widgets")
    }
}
