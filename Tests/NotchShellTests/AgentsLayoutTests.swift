import Foundation
import Testing
@testable import NotchShell

@Suite("Agents layout")
@MainActor
struct AgentsLayoutTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func item(_ id: String, _ status: IslandItem.Status, since offset: TimeInterval = 0) -> IslandItem {
        IslandItem(id: id, title: id, detail: nil, status: status, since: t0.addingTimeInterval(offset))
    }

    @Test("Working: earlier steps ticked, the last in progress")
    func working() {
        let rows = StepChecklist.rows(steps: ["Read a", "Ran test"], ending: .working)
        #expect(rows.map(\.mark) == [.done, .inProgress])
    }

    @Test("Waiting and done add their own closing row")
    func endings() {
        #expect(StepChecklist.rows(steps: ["Read a"], ending: .waiting).map(\.mark) == [.done, .waiting])
        #expect(StepChecklist.rows(steps: [], ending: .waiting).map(\.text) == ["Waiting for you"])
        #expect(StepChecklist.rows(steps: ["Read a"], ending: .done).last?.text == "Done")
    }

    @Test("The card's session goes in the left column, the rest below it")
    func focus() {
        let controller = NotchController()
        controller.setItems([item("a", .working), item("b", .needsYou), item("c", .idle)])
        var prompt = IslandPrompt(id: "p", title: "b", headline: "h", actions: [])
        prompt.itemID = "b"
        let focus = controller.state.sessionFocus(for: prompt)
        #expect(focus.focused?.id == "b")
        #expect(focus.others.map(\.id) == ["a", "c"])
    }

    @Test("A card from an unknown session still lists every session")
    func unknownFocus() {
        let controller = NotchController()
        controller.setItems([item("a", .working)])
        let focus = controller.state.sessionFocus(for: IslandPrompt(id: "p", title: "x", headline: "h", actions: []))
        #expect(focus.focused == nil)
        #expect(focus.others.map(\.id) == ["a"])
    }

    @Test("The most recently finished session gets the Done footer")
    func latestDone() {
        let controller = NotchController()
        controller.setItems([item("old", .done, since: 0), item("new", .done, since: 60), item("w", .working)])
        #expect(controller.state.latestDone?.id == "new")
    }
}
