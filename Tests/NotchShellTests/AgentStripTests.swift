import Testing
@testable import NotchShell

@Suite("Plan usage beside the notch")
@MainActor
struct AgentStripTests {
    @Test("Usage shows on Agents and Home only, and never when the setting is off")
    func tabs() {
        let controller = NotchController()
        controller.setGauges([IslandGauge(id: "five-hour", label: "5h", fraction: 0.04, caption: "4%")])
        for tab in IslandTab.allCases {
            controller.state.selectedTab = tab
            #expect(controller.state.stripGauges.isEmpty == (tab != .agents && tab != .home), "\(tab)")
        }
        controller.state.selectedTab = .agents
        controller.state.appearance.showMeters = false
        #expect(controller.state.stripGauges.isEmpty)
    }
}
