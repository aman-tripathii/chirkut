import Foundation
import Testing
@testable import NotchShell

@Suite("Attention")
struct AttentionTests {
    private func item(_ id: String, _ status: IslandItem.Status) -> IslandItem {
        IslandItem(id: id, title: id, detail: nil, status: status, since: Date(timeIntervalSince1970: 0))
    }

    @Test("A session that starts needing you is news; one that keeps needing you is not")
    func needsYou() {
        let first = Attention.between([item("a", .working)], [item("a", .needsYou)])
        #expect(first.needsYou.map(\.id) == ["a"])
        let again = Attention.between([item("a", .needsYou)], [item("a", .needsYou)])
        #expect(again.isEmpty)
        let brandNew = Attention.between([], [item("b", .needsYou)])
        #expect(brandNew.needsYou.map(\.id) == ["b"])
    }

    @Test("Finishing is news only for a session we saw working")
    func finished() {
        #expect(Attention.between([item("a", .working)], [item("a", .done)]).finished.map(\.id) == ["a"])
        #expect(Attention.between([item("a", .done)], [item("a", .done)]).finished.isEmpty)
        #expect(Attention.between([], [item("late", .done)]).finished.isEmpty)
    }

    @Test("Several changes at once are all reported")
    func mixed() {
        let attention = Attention.between(
            [item("a", .working), item("b", .working), item("c", .idle)],
            [item("a", .done), item("b", .needsYou), item("c", .working)]
        )
        #expect(attention.finished.map(\.id) == ["a"])
        #expect(attention.needsYou.map(\.id) == ["b"])
    }

    @Test("A failure is news once, and shows over work in progress but under a question")
    func failed() {
        #expect(Attention.between([item("a", .working)], [item("a", .failed)]).failed.map(\.id) == ["a"])
        #expect(Attention.between([item("a", .failed)], [item("a", .failed)]).isEmpty)
        #expect([item("a", .working), item("b", .failed)].headlineStatus == .failed)
        #expect([item("a", .needsYou), item("b", .failed)].headlineStatus == .needsYou)
    }
}
