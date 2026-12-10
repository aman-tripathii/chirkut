import Testing
@testable import NotchShell

@Suite("Settings the assistant may change")
struct AppearanceBySpeechTests {
    @Test("On and off, sizes within their limits, and named choices")
    func sets() throws {
        var look = IslandAppearance()
        #expect(try look.set("lyrics", to: "off") == "Lyrics is off." && !look.lyrics)
        #expect(try look.set("Character Size", to: "bigger") == "The character's size is now 120.")
        _ = try look.set("character_size", to: "999")
        #expect(look.creatureSize == 200)
        #expect(try look.set("character_size", to: "bigger").contains("already"))
        _ = try look.set("accent", to: "Amber")
        #expect(look.accent == .amber)
        _ = try look.set("character_out", to: "on")
        #expect(look.creature && look.character)
    }

    @Test("A wrong name or value says what is possible, and changes nothing")
    func refuses() {
        var look = IslandAppearance()
        let before = look
        #expect(throws: IslandAppearance.SettingProblem.self) { try look.set("accent", to: "purple") }
        #expect(throws: IslandAppearance.SettingProblem.self) { try look.set("accent", to: "blue") }
        #expect(throws: IslandAppearance.SettingProblem.self) { try look.set("accent", to: "pink") }
        #expect(throws: IslandAppearance.SettingProblem.self) { try look.set("lyrics", to: "maybe") }
        // Settings that ask macOS for a permission are not reachable by voice.
        #expect(throws: IslandAppearance.SettingProblem.self) { try look.set("downloads", to: "on") }
        #expect(throws: IslandAppearance.SettingProblem.self) { try look.set("beat_meter", to: "on") }
        #expect(look == before)
    }
}
