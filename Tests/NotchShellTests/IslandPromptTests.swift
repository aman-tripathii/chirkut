import Foundation
import Testing
@testable import NotchShell

@Suite("IslandPrompt")
struct IslandPromptTests {
    private let single = IslandPrompt.ChoiceGroup(
        text: "Which DB?", options: [.init(label: "Postgres", detail: nil), .init(label: "SQLite", detail: nil)],
        allowsMultiple: false
    )
    private let multi = IslandPrompt.ChoiceGroup(
        text: "Which features?",
        options: [.init(label: "Auth", detail: nil), .init(label: "Billing", detail: nil), .init(label: "Search", detail: nil)],
        allowsMultiple: true
    )

    private func prompt(_ groups: [IslandPrompt.ChoiceGroup]) -> IslandPrompt {
        IslandPrompt(id: "p", title: "t", headline: "h", choices: groups, actions: [], layout: .choices)
    }

    @Test("Single-choice picks replace; multi-choice picks toggle and stay sorted")
    func toggling() {
        let p = prompt([single, multi])
        var s = p.toggling([], group: 0, option: 1)
        #expect(s == [[1], []])
        s = p.toggling(s, group: 0, option: 0)
        #expect(s == [[0], []])
        s = p.toggling(s, group: 1, option: 2)
        s = p.toggling(s, group: 1, option: 0)
        #expect(s == [[0], [0, 2]])
        s = p.toggling(s, group: 1, option: 2)
        #expect(s == [[0], [0]])
    }

    @Test("Out-of-range taps change nothing")
    func outOfRange() {
        let p = prompt([single])
        #expect(p.toggling([[0]], group: 3, option: 0) == [[0]])
        #expect(p.toggling([[0]], group: 0, option: 9) == [[0]])
    }

    @Test("Complete only when every group has a pick")
    func completeness() {
        let p = prompt([single, multi])
        #expect(!p.isComplete([]))
        #expect(!p.isComplete([[0], []]))
        #expect(p.isComplete([[0], [1, 2]]))
    }

    @Test("A typed Other answer completes its group; blank text does not")
    func customCompletes() {
        let p = prompt([single, multi])
        #expect(p.isComplete([[], [1]], custom: [0: "DuckDB"]))
        #expect(!p.isComplete([[], [1]], custom: [0: "  "]))
        #expect(!p.isComplete([[], []], custom: [0: "DuckDB"]))
    }

    @Test("Card height follows the layout and the number of questions")
    func heights() {
        #expect(prompt([single]).height < prompt([single, multi]).height)
        let plan = IslandPrompt(id: "p", title: "t", headline: "h", body: "x", actions: [], layout: .long)
        let command = IslandPrompt(id: "p", title: "t", headline: "h", body: "x", actions: [])
        #expect(plan.height > command.height)
    }
}
