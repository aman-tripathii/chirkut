import Foundation
import Testing
@testable import NotchShell

@Suite("Quiet while the screen is shared")
struct SharingQuietTests {
    private let start = Date(timeIntervalSinceReferenceDate: 0)
    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    @Test("Quiet from the first moment of sharing until just after it")
    func follows() {
        var quiet = SharingQuiet()
        quiet.update(watched: false, at: at(0))
        #expect(!quiet.isQuiet)
        quiet.update(watched: true, at: at(2))
        #expect(quiet.isQuiet)
        quiet.update(watched: false, at: at(4))
        #expect(quiet.isQuiet, "a short gap, as when another window is picked in a call")
        quiet.update(watched: false, at: at(8))
        #expect(!quiet.isQuiet)
    }

    @Test("Ending it holds for this sharing, also over a short gap, and the next one is quiet again")
    func ended() {
        var quiet = SharingQuiet()
        quiet.end()   // nothing shared: must not silence the next sharing's quiet
        quiet.update(watched: true, at: at(0))
        #expect(quiet.isQuiet)
        quiet.end()
        #expect(!quiet.isQuiet)
        quiet.update(watched: false, at: at(2))
        quiet.update(watched: true, at: at(4))
        #expect(!quiet.isQuiet)
        quiet.update(watched: false, at: at(10))
        quiet.update(watched: true, at: at(12))
        #expect(quiet.isQuiet)
    }

    @Test("Switched off, sharing changes nothing; switched on during sharing, it counts at once")
    func switched() {
        var quiet = SharingQuiet(enabled: false)
        quiet.update(watched: true, at: at(0))
        #expect(!quiet.isQuiet)
        quiet.enabled = true
        #expect(quiet.isQuiet)
    }
}
