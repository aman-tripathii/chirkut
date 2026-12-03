import Foundation
import Testing
@testable import NotchShell

/// The global shortcuts' logic, driven without a window.
@Suite("Keyboard shortcuts")
@MainActor
struct KeyboardTests {
    private func question(_ id: String = "q", groups: Int = 1, onPick: String? = "answer") -> IslandPrompt {
        let group = IslandPrompt.ChoiceGroup(
            text: "Which?", options: [.init(label: "A", detail: nil), .init(label: "B", detail: nil)], allowsMultiple: false
        )
        return IslandPrompt(id: id, title: "t", headline: "h", choices: Array(repeating: group, count: groups),
                            actions: [.init(id: "answer", label: "Send", role: .primary, needsCompleteSelection: true)],
                            layout: .choices, actionOnPick: onPick)
    }

    @Test("⌃⌥2 picks the second option and answers a single question at once")
    func pickSingle() {
        let controller = NotchController()
        var fired: [(String, [[Int]])] = []
        controller.onPromptAction = { id, action, selections, _ in fired.append((action, selections)) }
        controller.setPrompts([question()])
        #expect(controller.pickNumbered(2))
        #expect(fired.count == 1 && fired[0].0 == "answer" && fired[0].1 == [[1]])
        #expect(!controller.pickNumbered(3), "no third option")
    }

    @Test("Numbers fill the first unanswered question; Return sends once all are answered")
    func pickSeveral() {
        let controller = NotchController()
        var fired = 0
        controller.onPromptAction = { _, _, _, _ in fired += 1 }
        controller.setPrompts([question(groups: 2, onPick: nil)])
        #expect(!controller.pressPrimary(), "Send is disabled until both are answered")
        controller.pickNumbered(1)
        controller.pickNumbered(2)
        #expect(controller.state.selection(for: controller.state.prompts[0]) == [[0], [1]])
        #expect(controller.pressPrimary())
        #expect(fired == 1)
    }

    @Test("Allowing a cut-off command first shows it in full; only the second press allows")
    func returnRespectsGate() {
        let controller = NotchController()
        var fired = 0
        controller.onPromptAction = { _, _, _, _ in fired += 1 }
        controller.setPrompts([IslandPrompt(
            id: "p", title: "t", headline: "Run command", body: String(repeating: "x", count: 500),
            actions: [.init(id: "allow", label: "Allow", role: .primary, needsFullView: true)],
            gatedUntilShown: true
        )])
        #expect(controller.pressPrimary())
        #expect(fired == 0, "the first press only reveals the command")
        #expect(controller.state.shownInFull.contains("p"))
        #expect(controller.pressPrimary())
        #expect(fired == 1)
    }
}
