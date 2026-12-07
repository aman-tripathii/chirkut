import Testing
@testable import NotchShell

@Suite("Opening a tab to type")
@MainActor
struct TypingTests {
    @Test("Escape closes an island opened to type")
    func escapeCloses() {
        let controller = NotchController()
        controller.toggleTyping(tab: .chat)
        #expect(controller.state.mode == .expanded)
        #expect(controller.state.selectedTab == .chat)
        controller.escape()
        #expect(controller.state.mode == .resting)
    }
}
