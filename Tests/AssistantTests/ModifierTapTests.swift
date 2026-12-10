import Testing
@testable import Assistant

/// A single key to talk: Right Option (or Right Command) tapped alone.
@Suite("Tapping the talk key")
struct ModifierTapTests {
    @Test("Pressed and let go on its own, quickly, is a tap")
    func tap() {
        var tap = ModifierTap(key: 61)
        let r8379 = tap.changed(key: 61, isDown: true, at: 0); #expect(!r8379)
        let r6360 = tap.changed(key: 61, isDown: false, at: 0.2); #expect(r6360)
    }

    @Test("Used with another key, as in typing ⌥V, it is not")
    func withAnotherKey() {
        var tap = ModifierTap(key: 61)
        _ = tap.changed(key: 61, isDown: true, at: 0)
        tap.otherKey()
        let r6360 = tap.changed(key: 61, isDown: false, at: 0.2); #expect(!r6360)
    }

    @Test("Held for long, or another modifier joined, it is not")
    func heldOrJoined() {
        var tap = ModifierTap(key: 61)
        _ = tap.changed(key: 61, isDown: true, at: 0)
        let r9184 = tap.changed(key: 61, isDown: false, at: 0.8); #expect(!r9184)
        _ = tap.changed(key: 61, isDown: true, at: 1)
        _ = tap.changed(key: 56, isDown: true, at: 1.05)
        let r1941 = tap.changed(key: 61, isDown: false, at: 1.1); #expect(!r1941)
    }

    @Test("The left Option key is not the talk key")
    func otherSide() {
        var tap = ModifierTap(key: 61)
        _ = tap.changed(key: 58, isDown: true, at: 0)
        let r7454 = tap.changed(key: 58, isDown: false, at: 0.1); #expect(!r7454)
    }
}
