import Foundation
import Testing
@testable import AgentBridge

@Suite("Usage windows across restarts")
struct RateRestoreTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("Restores windows that have not reset, drops ones that have")
    func restore() {
        var tracker = SessionTracker()
        let live = RateWindow(usedPercent: 42, resetsAt: now.addingTimeInterval(3600))
        let expired = RateWindow(usedPercent: 90, resetsAt: now.addingTimeInterval(-1))
        tracker.restoreRates(fiveHour: live, sevenDay: expired, updatedAt: now.addingTimeInterval(-7200), now: now)
        #expect(tracker.fiveHour == live)
        #expect(tracker.sevenDay == nil)
        #expect(tracker.ratesUpdatedAt == now.addingTimeInterval(-7200))
    }

    @Test("Nothing left means no update time either")
    func allExpired() {
        var tracker = SessionTracker()
        let expired = RateWindow(usedPercent: 90, resetsAt: now.addingTimeInterval(-1))
        tracker.restoreRates(fiveHour: expired, sevenDay: nil, updatedAt: now, now: now)
        #expect(tracker.fiveHour == nil && tracker.ratesUpdatedAt == nil)
    }

    @Test("A status line stamps the update time")
    func stamps() {
        var tracker = SessionTracker()
        let status: JSONValue = .object(["rate_limits": .object([
            "five_hour": .object(["used_percentage": .number(12), "resets_at": .number(1_800_003_600)]),
        ])])
        tracker.apply(HookEnvelope(sessionID: "s", hookEventName: "StatusLine", status: status), at: now)
        #expect(tracker.fiveHour?.usedPercent == 12)
        #expect(tracker.ratesUpdatedAt == now)
    }
}
