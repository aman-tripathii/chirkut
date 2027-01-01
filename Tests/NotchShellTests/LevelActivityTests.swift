import Foundation
import Testing
@testable import NotchShell

@Suite("Volume and brightness beside the notch")
@MainActor
struct LevelActivityTests {
    @Test("The first reading shows nothing, a change shows the new level")
    func change() {
        var watch = VolumeWatch()
        #expect(watch.take(device: 7, level: 0.5) == nil)
        #expect(watch.take(device: 7, level: 0.5625) == 0.5625)
        #expect(watch.take(device: 7, level: 0.5625) == nil)
        #expect(watch.take(device: 7, level: 0) == 0)
    }

    @Test("Switching to other speakers shows nothing, and neither does a device without a volume")
    func otherDevice() {
        var watch = VolumeWatch()
        _ = watch.take(device: 7, level: 0.5)
        #expect(watch.take(device: 9, level: 0.2) == nil)
        #expect(watch.take(device: 9, level: 0.25) == 0.25)
        #expect(watch.take(device: 9, level: nil) == nil)
        #expect(watch.take(device: 9, level: 0.25) == nil)
        #expect(watch.take(device: 9, level: 0.3) == 0.3)
    }

    @Test("The speaker grows with the volume and is crossed out at zero")
    func volumeSymbol() {
        #expect(IslandActivity.volume(0).leadingSymbol == "speaker.slash.fill")
        #expect(IslandActivity.volume(0.2).leadingSymbol == "speaker.wave.1.fill")
        #expect(IslandActivity.volume(0.5).leadingSymbol == "speaker.wave.2.fill")
        #expect(IslandActivity.volume(1).leadingSymbol == "speaker.wave.3.fill")
        #expect(IslandActivity.volume(1.7).bar == 1)
        #expect(IslandActivity.volume(-1).bar == 0)
    }

    @Test("Both are compact, keep one identity while the level moves, and differ from each other")
    func shape() {
        let volume = IslandActivity.volume(0.4), brightness = IslandActivity.brightness(0.9)
        #expect(volume.isCompact && brightness.isCompact)
        #expect(volume.id == IslandActivity.volume(0.8).id && volume.id != brightness.id)
        #expect(brightness.leadingSymbol == "sun.max.fill" && IslandActivity.brightness(0.1).leadingSymbol == "sun.min.fill")
        #expect(volume.trailingText == nil && volume.level == nil)
    }

    @Test("The closed island takes the compact wings for a level, as for charging")
    func width() {
        let state = NotchState()
        state.activity = .volume(0.5)
        let withLevel = state.islandSize.width
        state.activity = .charging(percent: 50)
        let charging = state.islandSize.width
        state.activity = IslandActivity(id: "wide", leadingText: "Charging")
        let wide = state.islandSize.width
        #expect(withLevel == charging && wide > withLevel)
    }

    @Test("The setting is on unless turned off, survives saving, and is reachable by voice")
    func setting() throws {
        var look = IslandAppearance()
        #expect(look.levelKeys)
        #expect(try look.set("volume and brightness", to: "off").isEmpty == false)
        #expect(!look.levelKeys)
        let saved = try JSONDecoder().decode(IslandAppearance.self, from: JSONEncoder().encode(look))
        let old = try JSONDecoder().decode(IslandAppearance.self, from: Data("{}".utf8))
        #expect(!saved.levelKeys && old.levelKeys)
    }
}
