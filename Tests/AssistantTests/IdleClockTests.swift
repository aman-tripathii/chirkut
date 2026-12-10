import Foundation
import Testing
@testable import Assistant

/// A wait the test releases by hand.
@MainActor
private final class Gate {
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private(set) var asked: [Duration] = []
    func wait(_ duration: Duration) async {
        asked.append(duration)
        await withCheckedContinuation { waiting.append($0) }
    }
    func open() { let now = waiting; waiting = []; now.forEach { $0.resume() } }
}

@MainActor
private func settle() async { for _ in 0..<20 { await Task.yield() } }

@MainActor
@Suite("Listening goes to sleep when idle")
struct IdleClockTests {
    @Test("After the chosen minutes with no conversation, it says so once")
    func fires() async {
        let gate = Gate()
        var idle = 0
        let clock = IdleClock(minutes: 5, wait: { await gate.wait($0) })
        clock.onIdle = { idle += 1 }
        clock.restart()
        await settle()
        #expect(gate.asked == [.seconds(300)])
        #expect(idle == 0)
        gate.open()
        await settle()
        #expect(idle == 1)
    }

    @Test("A conversation still going when the time is up keeps it listening")
    func busy() async {
        let gate = Gate()
        var idle = 0
        let clock = IdleClock(minutes: 3, wait: { await gate.wait($0) })
        clock.isBusy = { true }
        clock.onIdle = { idle += 1 }
        clock.restart()
        await settle()
        #expect(gate.asked == [.seconds(180)])
        gate.open()
        await settle()
        #expect(idle == 0)
    }

    @Test("A new conversation ending starts the count again from the full time")
    func restartCounts() async {
        let gate = Gate()
        var idle = 0
        let clock = IdleClock(minutes: 5, wait: { await gate.wait($0) })
        clock.onIdle = { idle += 1 }
        clock.restart()
        await settle()
        clock.restart()
        await settle()
        // The first wait was cancelled: opening both gates must give one sleep, not two.
        gate.open()
        await settle()
        #expect(idle == 1)
        #expect(gate.asked.count == 2)
    }

    @Test("Never: no count at all")
    func never() async {
        let gate = Gate()
        let clock = IdleClock(minutes: 0, wait: { await gate.wait($0) })
        clock.restart()
        await settle()
        #expect(gate.asked.isEmpty)
    }

    @Test("Stopped, it stays quiet")
    func stop() async {
        let gate = Gate()
        var idle = 0
        let clock = IdleClock(minutes: 5, wait: { await gate.wait($0) })
        clock.onIdle = { idle += 1 }
        clock.restart()
        await settle()
        clock.stop()
        gate.open()
        await settle()
        #expect(idle == 0)
    }

    @Test("The setting: five minutes until chosen, then the choice")
    func setting() {
        let defaults = UserDefaults(suiteName: "IdleClockTests")!
        defaults.removePersistentDomain(forName: "IdleClockTests")
        #expect(IdleClock.minutes(defaults) == 5)
        defaults.set(0, forKey: IdleClock.key)
        #expect(IdleClock.minutes(defaults) == 0)
        defaults.set(3, forKey: IdleClock.key)
        #expect(IdleClock.minutes(defaults) == 3)
        defaults.removePersistentDomain(forName: "IdleClockTests")
    }
}
