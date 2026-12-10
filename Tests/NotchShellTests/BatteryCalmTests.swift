import Testing
@testable import NotchShell

/// Calmer on battery: when it applies, and what it changes.
@Suite("Calmer on battery")
struct BatteryCalmTests {
    @Test("Calm on battery or in Low Power Mode, only with the setting on")
    func when() {
        #expect(BatteryCalm.isCalm(setting: true, onAdapter: false, lowPower: false))
        #expect(BatteryCalm.isCalm(setting: true, onAdapter: true, lowPower: true))
        #expect(!BatteryCalm.isCalm(setting: true, onAdapter: true, lowPower: false))
        #expect(!BatteryCalm.isCalm(setting: false, onAdapter: false, lowPower: true))
    }

    @Test("Listening stops after 3 quiet minutes at most; a shorter choice and Never are kept")
    func idle() {
        #expect(BatteryCalm.idle(chosen: 5, calm: true) == 3)
        #expect(BatteryCalm.idle(chosen: 3, calm: true) == 3)
        #expect(BatteryCalm.idle(chosen: 0, calm: true) == 0)
        #expect(BatteryCalm.idle(chosen: 5, calm: false) == 5)
    }

    @Test("The character runs at most 12 frames a second; slower states are left alone")
    func frames() {
        #expect(BatteryCalm.frames(24, calm: true) == 12)
        #expect(BatteryCalm.frames(2, calm: true) == 2)
        #expect(BatteryCalm.frames(24, calm: false) == 24)
    }
}
