import Foundation
import Synchronization
import Testing
@testable import AgentBridge

@Suite("Hook gone while waiting")
@MainActor
struct HookGoneTests {
    @Test("The wait ends with no decision as soon as the hook is gone")
    func endsWait() async {
        let gone = Flag()
        let started = Date()
        let task = Task {
            await HookServer.decide(HookEnvelope(sessionID: "s", hookEventName: "PermissionRequest"),
                                    handler: { _ in try? await Task.sleep(for: .seconds(30)); return .allowPermission() },
                                    timeout: 60, peerGone: { gone.value })
        }
        try? await Task.sleep(for: .milliseconds(100))
        gone.set()
        #expect(await task.value == nil)
        #expect(Date().timeIntervalSince(started) < 3)
    }

    @Test("A card whose hook went away closes and reports answered elsewhere")
    func cardCloses() async {
        let queue = ApprovalQueue()
        var settled: [String] = []
        queue.onSettledElsewhere = { settled.append($0) }
        let task = Task { await queue.request(HookEnvelope(sessionID: "s1", hookEventName: "PermissionRequest", toolName: "Bash")) }
        while queue.pending.isEmpty { await Task.yield() }
        task.cancel()
        #expect(await task.value == nil)
        while !queue.pending.isEmpty { await Task.yield() }
        #expect(settled == ["s1"])
    }
}

final class Flag: Sendable {
    private let state = Mutex(false)
    var value: Bool { state.withLock { $0 } }
    func set() { state.withLock { $0 = true } }
}
