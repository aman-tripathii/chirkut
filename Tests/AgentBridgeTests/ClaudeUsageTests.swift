import Foundation
import Testing
@testable import AgentBridge

/// Shapes from a real `get_usage` answer (Claude Code 2.1.334, 2026-12-02).
@Suite("Claude usage probe")
struct ClaudeUsageTests {
    private let now = ClaudeUsage.date("2026-12-02T18:00:00Z")!

    private func response(_ limits: [String: JSONValue], available: Bool = true) -> JSONValue {
        .object(["rate_limits_available": .bool(available), "rate_limits": .object(limits),
                 "subscription_type": .string("max")])
    }

    @Test("Reads the windows present; an idle five-hour window is simply absent")
    func parses() throws {
        let reading = try #require(ClaudeUsage.parse(response([
            "seven_day": .object(["utilization": .number(34), "resets_at": .string("2026-12-06T09:59:59.528445+00:00")]),
            "extra_usage": .object(["utilization": .null, "resets_at": .null]),
        ]), now: now))
        #expect(reading.sevenDay?.usedPercent == 34)
        #expect(reading.sevenDay?.resetsAt == ClaudeUsage.date("2026-12-06T09:59:59.528445+00:00"))
        #expect(reading.fiveHour == nil)
    }

    @Test("No limits, or only windows that already reset, gives nothing")
    func empty() {
        #expect(ClaudeUsage.parse(response([:], available: false), now: now) == nil)
        #expect(ClaudeUsage.parse(response([
            "five_hour": .object(["utilization": .number(80), "resets_at": .string("2026-12-02T17:00:00Z")]),
        ]), now: now) == nil)
    }

    @Test("The probe never runs hooks, tools or MCP servers, and keeps no session")
    func inert() {
        let args = ClaudeUsage.arguments
        #expect(args.contains("{\"disableAllHooks\":true}"))
        #expect(args.contains("--no-session-persistence"))
        #expect(args.contains("--strict-mcp-config"))
        #expect(args[args.firstIndex(of: "--tools")! + 1] == "")
    }

    @Test("A direct reading replaces older numbers; a missing window clears its gauge")
    func applies() {
        var tracker = SessionTracker()
        let old = RateWindow(usedPercent: 70, resetsAt: now.addingTimeInterval(3600))
        tracker.restoreRates(fiveHour: old, sevenDay: old, updatedAt: now.addingTimeInterval(-900), now: now)
        let week = RateWindow(usedPercent: 34, resetsAt: now.addingTimeInterval(86_400))
        tracker.applyUsage(ClaudeUsage.Reading(fiveHour: nil, sevenDay: week), at: now)
        #expect(tracker.fiveHour == nil)
        #expect(tracker.sevenDay == week)
        #expect(tracker.ratesUpdatedAt == now)
    }
}
