import Foundation
import Testing
@testable import NotchShell

@Suite("Island tabs")
@MainActor
struct IslandTabTests {
    @Test("Opening on a tab selects it and keeps the island open until visited")
    func openPins() {
        let controller = NotchController()
        controller.open(tab: .chat)
        #expect(controller.state.selectedTab == .chat)
        #expect(controller.state.pinnedOpen)
        #expect(controller.state.mode == .expanded)
    }

    @Test("A waiting card switches to the Agents tab")
    func alertWins() {
        let controller = NotchController()
        controller.selectTab(.music)
        controller.setPrompts([IslandPrompt(id: "p", title: "t", headline: "h", body: "ls",
                                            actions: [.init(id: "allow", label: "Allow", role: .primary)])])
        #expect(controller.state.selectedTab == .agents)
    }

    @Test("Agents and Settings cannot be hidden")
    func alwaysVisible() {
        #expect(!IslandTab.agents.canHide && !IslandTab.settings.canHide)
        #expect(IslandTab.music.canHide)
        let controller = NotchController()
        controller.selectTab(.music)
        controller.setVisibleTabs([.agents, .chat, .settings])
        #expect(controller.state.selectedTab == .agents, "a hidden tab is not left selected")
    }

    @Test("Hiding and showing a tab keeps the usual order and is remembered")
    func toggleTab() {
        defer { UserDefaults.standard.removeObject(forKey: NotchController.hiddenTabsKey) }
        let controller = NotchController()
        controller.setTab(.music, visible: false)
        #expect(controller.state.visibleTabs == [.home, .agents, .chat, .calendar, .clipboard, .shelf, .prompter, .settings])
        #expect(UserDefaults.standard.stringArray(forKey: NotchController.hiddenTabsKey) == ["music"])
        controller.setTab(.music, visible: true)
        #expect(controller.state.visibleTabs == IslandTab.allCases)
        controller.setTab(.settings, visible: false)
        #expect(controller.state.visibleTabs.contains(.settings))
    }
}
