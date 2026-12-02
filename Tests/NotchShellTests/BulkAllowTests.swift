import Foundation
import Testing
@testable import NotchShell

@Suite("Allow all in the island")
@MainActor
struct BulkAllowTests {
    private func bulk(_ count: Int, leftOut: Int = 0) -> IslandBulkAllow {
        IslandBulkAllow(entries: (0..<count).map { .init(id: "p\($0)", title: "proj · Run command", detail: "npm test") },
                        leftOut: leftOut)
    }

    @Test("Nothing is sent without opening the list first")
    func twoSteps() {
        let controller = NotchController()
        var sent: [String]?
        controller.onBulkAllow = { sent = $0 }
        controller.setBulkAllow(bulk(3))
        controller.confirmBulkAllow()
        #expect(sent == nil, "confirm without review does nothing")
        controller.toggleBulkReview()
        #expect(controller.state.bulkReviewOpen)
        controller.confirmBulkAllow()
        #expect(sent == ["p0", "p1", "p2"])
        #expect(!controller.state.bulkReviewOpen)
    }

    @Test("Offered only for two or more; a shrinking queue closes the list")
    func offered() {
        let controller = NotchController()
        controller.setBulkAllow(bulk(1))
        controller.toggleBulkReview()
        #expect(!controller.state.bulkReviewOpen)
        controller.setBulkAllow(bulk(2))
        controller.toggleBulkReview()
        #expect(controller.state.bulkReviewOpen)
        controller.setBulkAllow(bulk(1))
        #expect(!controller.state.bulkReviewOpen)
    }

    @Test("A request arriving while the list is open is not added; one answered elsewhere drops out")
    func frozenList() {
        let controller = NotchController()
        var sent: [String]?
        controller.onBulkAllow = { sent = $0 }
        controller.setBulkAllow(bulk(3))
        controller.toggleBulkReview()
        controller.setBulkAllow(IslandBulkAllow(entries: bulk(4).entries.filter { $0.id != "p1" }, leftOut: 0))
        #expect(controller.state.bulkReviewEntries.map(\.id) == ["p0", "p2"])
        controller.confirmBulkAllow()
        #expect(sent == ["p0", "p2"])
    }
}
