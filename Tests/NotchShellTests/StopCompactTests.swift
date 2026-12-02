import Foundation
import Testing
@testable import NotchShell

@Suite("Stop and Compact")
@MainActor
struct StopCompactTests {
    private func item(_ id: String, stop: Bool = false, compact: Bool = false) -> IslandItem {
        IslandItem(id: id, title: id, detail: nil, status: stop ? .working : .done, since: Date(),
                   canStop: stop, canCompact: compact)
    }

    @Test("Compact needs a second press; the first only arms it")
    func compactConfirms() {
        let controller = NotchController()
        var sent: [String] = []
        controller.onItemCompact = { sent.append($0) }
        controller.setItems([item("a", compact: true)])
        controller.pressCompact(itemID: "a")
        #expect(sent.isEmpty)
        #expect(controller.state.compactArmedID == "a")
        controller.pressCompact(itemID: "a")
        #expect(sent == ["a"])
        #expect(controller.state.compactArmedID == nil)
    }

    @Test("Buttons do nothing on a row that does not offer them")
    func gated() {
        let controller = NotchController()
        var stopped: [String] = []
        var compacted: [String] = []
        controller.onItemStop = { stopped.append($0) }
        controller.onItemCompact = { compacted.append($0) }
        controller.setItems([item("w"), item("x", stop: true)])
        controller.pressStop(itemID: "w")
        controller.pressCompact(itemID: "w")
        controller.pressCompact(itemID: "w")
        controller.pressStop(itemID: "x")
        #expect(stopped == ["x"])
        #expect(compacted.isEmpty)
    }
}
