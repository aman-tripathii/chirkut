import Foundation
import Testing
@testable import Assistant

/// Settings › Shortcuts: changing a shortcut, refusing ones that would clash or take over typing,
/// and keeping changes across launches.
@Suite("Editable shortcuts")
struct ShortcutMapTests {
    let ctrlOpt = HotKeyCombo.control | HotKeyCombo.option

    @Test("Untouched, every action has its standard ⌃⌥ shortcut")
    func standard() {
        let map = ShortcutMap()
        #expect(map.isAllStandard)
        #expect(map.active.count == ShortcutAction.allCases.count)
        #expect(map.combo(for: .toggleNotch)?.display == "⌃⌥Space")
        // No two standard shortcuts collide, and none is an answer key.
        let combos = map.active.map(\.1)
        for (i, a) in combos.enumerated() {
            #expect(!combos[(i + 1)...].contains { $0.sameKeys(as: a) })
            #expect(!ShortcutMap.answerKeys.contains { $0.sameKeys(as: a) })
        }
    }

    @Test("A new shortcut replaces the old one; the old keys are free again")
    func change() throws {
        var map = ShortcutMap()
        let new = HotKeyCombo(keyCode: 40, modifiers: HotKeyCombo.command | HotKeyCombo.shift, label: "K")
        try map.set(new, for: .typeInChat)
        #expect(map.combo(for: .typeInChat) == new)
        #expect(map.combo(for: .typeInChat)?.display == "⇧⌘K")
        // ⌃⌥C now belongs to nobody, so another action may take it.
        try map.set(ShortcutAction.typeInChat.standard, for: .mute)
        #expect(map.combo(for: .mute)?.display == "⌃⌥C")
    }

    @Test("Refused: no modifier, Shift alone, another action's keys, an answer key")
    func refusals() {
        var map = ShortcutMap()
        let bare = HotKeyCombo(keyCode: 0, modifiers: 0, label: "A")
        let shifted = HotKeyCombo(keyCode: 0, modifiers: HotKeyCombo.shift, label: "A")
        let taken = HotKeyCombo(keyCode: 0, modifiers: ctrlOpt, label: "A")
        #expect(throws: ShortcutMap.Refusal.needsModifier) { try map.set(bare, for: .mute) }
        #expect(throws: ShortcutMap.Refusal.needsModifier) { try map.set(shifted, for: .mute) }
        #expect(throws: ShortcutMap.Refusal.taken(by: .showWaiting)) { try map.set(taken, for: .mute) }
        #expect(throws: ShortcutMap.Refusal.answerKey) { try map.set(ShortcutMap.answerKeys[2], for: .mute) }
        // Its own keys again are fine (it is not "taken" by itself).
        #expect(map.refusal(ShortcutAction.mute.standard, for: .mute) == nil)
        #expect(map.combo(for: .mute) == ShortcutAction.mute.standard)
    }

    @Test("Turned off, a shortcut is not registered; reset brings it back")
    func offAndReset() throws {
        var map = ShortcutMap()
        map.turnOff(.quietHour)
        #expect(map.combo(for: .quietHour) == nil)
        #expect(!map.active.contains { $0.0 == .quietHour })
        map.reset(.quietHour)
        #expect(map.combo(for: .quietHour) == ShortcutAction.quietHour.standard && map.isAllStandard)
    }

    @Test("Resetting one takes its keys back from whichever action borrowed them")
    func resetTakesBack() throws {
        var map = ShortcutMap()
        try map.set(HotKeyCombo(keyCode: 40, modifiers: ctrlOpt, label: "K"), for: .mute)
        try map.set(ShortcutAction.mute.standard, for: .stopTalking) // ⌃⌥M is free, S borrows it
        map.reset(.mute)
        #expect(map.combo(for: .mute) == ShortcutAction.mute.standard)
        #expect(map.combo(for: .stopTalking) == nil)
        let combos = map.active.map(\.1)
        #expect(Set(combos.map { [$0.keyCode, $0.modifiers] }).count == combos.count)
    }

    @Test("Setting the standard keys back counts as untouched")
    func backToStandard() throws {
        var map = ShortcutMap()
        try map.set(HotKeyCombo(keyCode: 40, modifiers: ctrlOpt, label: "K"), for: .mute)
        try map.set(ShortcutAction.mute.standard, for: .mute)
        #expect(map.isStandard(.mute) && map.isAllStandard)
    }

    @Test("Changes survive a relaunch; unknown or clashing stored entries are dropped")
    func storage() throws {
        let defaults = try #require(UserDefaults(suiteName: "chirkut-shortcuts-\(UUID().uuidString)"))
        var map = ShortcutMap()
        try map.set(HotKeyCombo(keyCode: 40, modifiers: HotKeyCombo.command | HotKeyCombo.option, label: "K"), for: .typeInChat)
        map.turnOff(.quietHour)
        map.save(defaults)
        #expect(ShortcutMap.load(defaults) == map)

        // A newer version's action, and a stored combo that clashes with a standard one.
        let foreign = #"[{"action":"summonDragon","combo":null},{"action":"mute","combo":{"keyCode":0,"modifiers":6144,"label":"A"}}]"#
        defaults.set(Data(foreign.utf8), forKey: ShortcutMap.key)
        let loaded = ShortcutMap.load(defaults)
        #expect(loaded.isAllStandard)

        ShortcutMap().save(defaults)
        #expect(defaults.data(forKey: ShortcutMap.key) == nil)
    }
}

/// Settings › Shortcuts › Talk key › "Option, tapped twice".
@Suite("Double-tapping Option")
struct ModifierDoubleTapTests {
    private func tap(_ d: inout ModifierDoubleTap, _ key: UInt16, at t: Double) -> Bool {
        let down = d.changed(key: key, isDown: true, at: t)
        let up = d.changed(key: key, isDown: false, at: t + 0.08)
        return down || up
    }

    @Test("Two quick taps of the same Option key start talking; one does nothing")
    func twice() {
        var d = ModifierDoubleTap()
        #expect(!tap(&d, 61, at: 0))
        #expect(tap(&d, 61, at: 0.25))
        // The pair is used up: a third tap starts a new pair.
        #expect(!tap(&d, 61, at: 0.5))
        var left = ModifierDoubleTap()
        #expect(!tap(&left, 58, at: 0) && tap(&left, 58, at: 0.3))
    }

    @Test("Too slow, or left then right, is no double tap")
    func notAPair() {
        var d = ModifierDoubleTap()
        _ = tap(&d, 61, at: 0)
        #expect(!tap(&d, 61, at: 1.0))
        var mixed = ModifierDoubleTap()
        _ = tap(&mixed, 58, at: 0)
        #expect(!tap(&mixed, 61, at: 0.2))
    }

    @Test("Typing between the taps, or another modifier, breaks the pair")
    func interrupted() {
        var d = ModifierDoubleTap()
        _ = tap(&d, 61, at: 0)
        d.otherKey()
        #expect(!tap(&d, 61, at: 0.2))
        var shift = ModifierDoubleTap()
        _ = tap(&shift, 61, at: 0)
        _ = shift.changed(key: 56, isDown: true, at: 0.12)
        _ = shift.changed(key: 56, isDown: false, at: 0.15)
        #expect(!tap(&shift, 61, at: 0.2))
    }

    @Test("Option held down, as in ⌥-dragging, is no tap at all")
    func held() {
        var d = ModifierDoubleTap()
        _ = d.changed(key: 61, isDown: true, at: 0)
        _ = d.changed(key: 61, isDown: false, at: 0.9)
        #expect(!tap(&d, 61, at: 1.0))
    }
}
