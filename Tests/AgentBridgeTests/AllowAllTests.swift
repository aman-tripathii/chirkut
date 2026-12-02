import Foundation
import Testing
@testable import AgentBridge

@Suite("Allow all")
@MainActor
struct AllowAllTests {
    private func bash(_ session: String, _ command: String) -> HookEnvelope {
        HookEnvelope(sessionID: session, hookEventName: "PermissionRequest", cwd: "/x/\(session)", toolName: "Bash",
                     toolInput: .object(["command": .string(command)]))
    }

    private func show(_ queue: ApprovalQueue, _ envelope: HookEnvelope) async -> Task<HookDecision?, Never> {
        let before = queue.pending.count
        let task = Task { await queue.request(envelope) }
        while queue.pending.count == before { await Task.yield() }
        return task
    }

    @Test("Only plain, readable, unflagged permission requests qualify")
    func filter() {
        let question = HookEnvelope(sessionID: "q", hookEventName: "PermissionRequest", toolName: "AskUserQuestion")
        let long = bash("l", (1...200).map { "echo \($0)" }.joined(separator: "\n"))
        let pending = [bash("a", "npm test"), bash("b", "rm -rf /tmp/build"), question, long, bash("c", "git status")]
            .map { ApprovalQueue.Pending(id: UUID(), envelope: $0, receivedAt: .now) }
        let safe = ApprovalQueue.safeToAllowTogether(pending).map(\.envelope.sessionID)
        #expect(safe == ["a", "c"])
    }

    @Test("Allows exactly the listed cards and leaves the rest waiting")
    func allowsListed() async {
        let queue = ApprovalQueue()
        let first = await show(queue, bash("a", "npm test"))
        let second = await show(queue, bash("b", "git status"))
        let third = await show(queue, bash("c", "ls"))
        let ids = queue.pending.prefix(2).map(\.id)
        let allowed = queue.allowAll(ids + [UUID()])
        #expect(allowed == ids, "an id that is no longer waiting is skipped")
        #expect(await first.value == .allowPermission())
        #expect(await second.value == .allowPermission())
        #expect(queue.pending.map(\.envelope.sessionID) == ["c"])
        queue.answer(queue.pending[0].id, with: .deny)
        _ = await third.value
    }
}
