import Foundation
import Testing
@testable import NotchShell

@Suite("Keyboard ownership")
@MainActor
struct KeyboardOwnershipTests {
    @Test("Only the Chat tab keeps the keyboard by itself")
    func typingTabs() {
        #expect(NotchController.tabTypes(.chat))
        for tab in [IslandTab.agents, .music, .calendar, .settings] { #expect(!NotchController.tabTypes(tab)) }
    }

    @Test("Escape closes the reply, the new-session form and any Other field")
    func escapeCloses() {
        let controller = NotchController()
        controller.setItems([IslandItem(id: "a", title: "a", detail: nil, status: .idle, since: Date(), canReply: true)])
        controller.startReply(itemID: "a")
        controller.setLauncher(IslandLauncher(agents: [.init(id: "claude", label: "Claude Code")], projects: []))
        controller.openLauncher()
        controller.escape()
        #expect(controller.state.replyingItemID == nil)
        #expect(!controller.state.launcherOpen)
        #expect(controller.state.otherOpen.isEmpty)
    }
}
