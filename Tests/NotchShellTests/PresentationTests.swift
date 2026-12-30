import CoreGraphics
import Foundation
import Testing
@testable import NotchShell

/// docs/NOTCH-V3.md phase 2: banners alone while peeking, the Done view, collapsed activities.
@Suite("Presentation")
@MainActor
struct PresentationTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func item(_ id: String, _ status: IslandItem.Status, since: TimeInterval = 0, steps: [String] = []) -> IslandItem {
        IslandItem(id: id, title: id, detail: nil, status: status, since: t0.addingTimeInterval(since), steps: steps)
    }

    private func command(_ id: String = "p") -> IslandPrompt {
        IslandPrompt(id: id, title: "proj", headline: "Run command", body: "npm run build",
                     actions: [.init(id: "deny", label: "Deny", role: .destructive),
                               .init(id: "allow", label: "Allow", role: .primary)])
    }

    @Test("A peek with a banner shows the banner alone, without tabs; hovering turns it into the panel")
    func bannerThenPanel() async {
        NotchController.hoverOpenDelay = .milliseconds(20)
        let controller = NotchController()
        controller.showBanner(IslandBanner(id: "b", symbol: "checkmark", title: "proj finished", subtitle: "ok",
                                           until: Date().addingTimeInterval(30)))
        #expect(controller.state.mode == .expanded)
        #expect(controller.state.presentation == .banner)
        #expect(!controller.state.showsMenu)
        controller.setHovering(true)
        // Other tests keep the main thread busy, so wait for it instead of a fixed time.
        for _ in 0..<100 where controller.state.presentation != .panel { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(controller.state.presentation == .panel)
        #expect(controller.state.showsMenu)
    }

    @Test("The menu sits half on each side of the notch and hardly widens any tab; meters it cannot hold get a line")
    func menuFits() {
        let controller = NotchController(), state = controller.state
        state.geometry = NotchGeometry(kind: .hardwareNotch, restingFrame: CGRect(x: 663, y: 950, width: 185, height: 32))
        state.screenWidth = 1512
        state.mode = .expanded
        #expect(state.showsMenu)
        let count = IslandTab.allCases.count
        #expect(NotchLayout.menuWidth(cutout: 185, tabs: count) <= 520)
        #expect(NotchLayout.menuWidth(cutout: 185, tabs: 8) <= 460)
        for tab in IslandTab.allCases {
            state.selectedTab = tab
            let own = NotchLayout.openSize(state.openContent, restingHeight: 32, screenWidth: 1512).width
            #expect(state.islandSize.width == max(own, NotchLayout.menuWidth(cutout: 185, tabs: count)), "\(tab)")
        }
        state.selectedTab = .agents
        let without = state.islandSize
        state.gauges = [IslandGauge(id: "five-hour", label: "5h", fraction: 0.2, caption: "20%")]
        #expect(state.showsAgentRow(width: without.width))
        #expect(state.islandSize.height == without.height + NotchLayout.agentRowHeight + 6)
        #expect(!state.showsAgentRow(width: 1000), "a wide Home keeps them in the menu")
        state.selectedTab = .music
        #expect(!state.showsAgentRow(width: 500))
    }

    @Test("An empty chat is short, and grows with the first message")
    func chatRoom() {
        let state = NotchController().state
        state.mode = .expanded
        state.selectedTab = .chat
        state.chatRoom = { (.empty, false) }
        let empty = state.islandSize.height
        state.chatRoom = { (.empty, true) }
        #expect(state.islandSize.height > empty)
        state.chatRoom = { (.talking, false) }
        #expect(state.islandSize.height > empty + 100)
    }

    @Test("Smaller text does not cut the Music tab: its art and buttons keep their size")
    func musicHeight() {
        var small = IslandAppearance(), normal = IslandAppearance()
        small.textOffset = -3
        normal.textOffset = 0
        func height(_ look: IslandAppearance, _ tab: IslandTab) -> CGFloat {
            NotchLayout.openSize(.init(tab: tab, hasMedia: true), restingHeight: 32, appearance: look).height
        }
        #expect(height(small, .music) == height(normal, .music))
        #expect(height(small, .chat) < height(normal, .chat))
    }

    @Test("A short command arriving peeks as a banner with its answers; the shortcut opens the panel")
    func quickPrompt() {
        let controller = NotchController()
        controller.setPrompts([command()])
        #expect(controller.state.quickPrompt?.id == "p")
        #expect(controller.state.presentation == .banner)
        controller.toggleOpen() // close
        controller.toggleOpen() // open from the shortcut
        #expect(controller.state.presentation == .panel)
    }

    @Test("Prompts with choices, cut-off bodies or no primary answer are never quick")
    func notQuick() {
        let state = NotchState()
        state.prompts = [IslandPrompt(id: "g", title: "t", headline: "h", body: "long",
                                      actions: [.init(id: "allow", label: "Allow", role: .primary)], gatedUntilShown: true)]
        #expect(state.quickPrompt == nil)
        state.prompts = [IslandPrompt(id: "q", title: "t", headline: "h", body: "x",
                                      actions: [.init(id: "terminal", label: "Use terminal", role: .secondary)])]
        #expect(state.quickPrompt == nil)
    }

    @Test("The Done view centres on the latest finish only while nothing works or waits")
    func doneFocus() {
        let controller = NotchController()
        controller.setItems([item("old", .done, since: 0), item("new", .done, since: 60, steps: ["Edit a"])])
        #expect(controller.state.doneFocus?.id == "new")
        if case .done = controller.state.openContent.agents {} else { Issue.record("expected the Done layout") }
        controller.setItems([item("new", .done, since: 60), item("w", .working)])
        #expect(controller.state.doneFocus == nil)
    }

    @Test("An activity widens the resting island on both sides and goes away on its own")
    func activity() async {
        let controller = NotchController()
        let before = controller.state.islandSize
        controller.showActivity(.charging(percent: 81), for: .milliseconds(60))
        #expect(controller.state.islandSize.width == before.width + 2 * NotchLayout.compactActivityWing + 2 * NotchLayout.restingShoulder)
        // The 60 ms timer's task can run late when the whole suite runs in parallel: a fixed 150 ms wait failed once in
        // about ten full runs (2026-12-18). Wait until it clears, two seconds at most.
        for _ in 0..<40 where controller.state.activity != nil { try? await Task.sleep(for: .milliseconds(50)) }
        #expect(controller.state.activity == nil)
        #expect(controller.state.islandSize == before)
    }

    @Test("Charging is compact: a battery filled to the level, and the percent")
    func charging() {
        let activity = IslandActivity.charging(percent: 81)
        #expect(activity.isCompact && activity.level == 0.81)
        #expect(activity.leadingText == nil && activity.trailingText == "81%")
        #expect(IslandActivity.charging(percent: 140).trailingText == "100%")
        #expect(IslandActivity.charging(percent: -5).level == 0)
    }

    /// 2026-12-09: the user found the 540-point banner large; it is about a sixth narrower.
    @Test("A banner is one row: short, and narrower than it was")
    func bannerSize() {
        let size = NotchLayout.bannerSize(restingHeight: 37), shoulders = 2 * NotchLayout.openShoulder
        #expect(size.width - shoulders <= 470 && size.width - shoulders >= 440 && size.height < 130)
    }
}

@Suite("Orders from the 2026-12-09 trial")
struct TrialOrderTests {
    @Test("Go left and sit (there) is an order to the character", arguments: ["go left and sit there", "go left and sit"])
    func goLeft(heard: String) {
        guard case .character(let order)? = SpokenCommand.parse(heard) else { Issue.record("not an order: \(heard)"); return }
        #expect(order.places.contains(.left))
    }
}
