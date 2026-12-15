import Foundation
import Testing
@testable import Assistant

@MainActor
@Suite("Approval queue")
struct ApprovalQueueTests {
    @Test("Allow and Deny answer the question and take the card down")
    func answers() async {
        let queue = ApprovalQueue(prefix: "t-", timeout: .seconds(60))
        let asked = Task { await queue.ask(title: "Send", detail: "to Ravi") }
        while queue.items.isEmpty { await Task.yield() }
        queue.resolve(queue.items[0].id, allow: true)
        #expect(await asked.value == true)
        #expect(queue.items.isEmpty)
    }

    @Test("A stopped run declines at once and its card goes, without waiting for the timeout")
    func cancelled() async {
        let queue = ApprovalQueue(prefix: "t-", timeout: .seconds(60))
        let began = ContinuousClock.now
        let asked = Task { await queue.ask(title: "Delete", detail: "3 files") }
        while queue.items.isEmpty { await Task.yield() }
        asked.cancel()
        #expect(await asked.value == false)
        while !queue.items.isEmpty { await Task.yield() }
        #expect(ContinuousClock.now - began < .seconds(5))
    }

    @Test("Cancelled before asking: declined, and no card ever shows")
    func cancelledFirst() async {
        let queue = ApprovalQueue(prefix: "t-", timeout: .seconds(60))
        var shown = 0
        queue.onChange = { shown += 1 }
        let asked = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await queue.ask(title: "Send", detail: "")
        }
        #expect(await asked.value == false)
        #expect(shown == 0 && queue.items.isEmpty)
    }

    @Test("No answer within the timeout declines")
    func timesOut() async {
        let queue = ApprovalQueue(prefix: "t-", timeout: .milliseconds(50))
        #expect(await queue.ask(title: "Send", detail: "") == false)
        #expect(queue.items.isEmpty)
    }
}
