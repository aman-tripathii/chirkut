import Foundation
import Testing
@testable import NotchShell

@Suite("Island banner")
@MainActor
struct IslandBannerTests {
    private func banner(_ id: String = "meeting-1") -> IslandBanner {
        IslandBanner(id: id, symbol: "calendar", title: "Standup", subtitle: "In 4 min", tint: .soon,
                     actions: [.init(id: "join", label: "Join", isPrimary: true)],
                     until: Date().addingTimeInterval(300))
    }

    @Test("A banner opens the island without changing the tab")
    func peeks() {
        let controller = NotchController()
        controller.selectTab(.music)
        controller.showBanner(banner())
        #expect(controller.state.banner?.id == "meeting-1")
        #expect(controller.state.mode == .expanded)
        #expect(controller.state.selectedTab == .music)
    }

    @Test("Pressing a button reports it and closes the banner")
    func press() {
        let controller = NotchController()
        var pressed: (String, String)?
        controller.onBannerAction = { pressed = ($0, $1) }
        controller.showBanner(banner())
        controller.pressBanner("join")
        #expect(pressed?.0 == "meeting-1" && pressed?.1 == "join")
        #expect(controller.state.banner == nil)
    }

    @Test("A newer banner replaces the old one")
    func replaces() {
        let controller = NotchController()
        controller.showBanner(banner("meeting-1"))
        controller.showBanner(banner("meeting-2"))
        #expect(controller.state.banner?.id == "meeting-2")
        controller.dismissBanner()
        #expect(controller.state.banner == nil)
    }

    @Test("The earbuds' battery fills in on the banner already showing, and not on a newer one")
    func updatesBattery() {
        let controller = NotchController()
        let until = Date().addingTimeInterval(6)
        controller.showBanner(.connected(name: "Buds", symbol: "earbuds", battery: nil, until: until))
        #expect(controller.state.banner?.ring == nil)
        controller.updateBanner(.connected(name: "Buds", symbol: "earbuds", battery: 80, until: until))
        #expect(controller.state.banner?.ring == 0.8)
        controller.showBanner(banner("meeting-1"))
        controller.updateBanner(.connected(name: "Buds", symbol: "earbuds", battery: 90, until: until))
        #expect(controller.state.banner?.id == "meeting-1")
    }

    private func done(_ id: String, canReply: Bool = true, answer: String? = "Fixed the redirect loop.") -> IslandItem {
        IslandItem(id: id, title: id, detail: nil, status: .done, since: Date(), canReply: canReply, answer: answer)
    }

    @Test("One finish: its answer, Open, and Reply when typing works")
    func finishedOne() throws {
        let banner = try #require(IslandBanner.finished([done("sakama")], until: Date()))
        #expect(banner.title == "sakama finished")
        #expect(banner.subtitle == "Fixed the redirect loop.")
        #expect(banner.actions.map(\.id) == [IslandBanner.openAction, IslandBanner.replyAction])
        #expect(banner.finishedItemID == "sakama")
        let noReply = try #require(IslandBanner.finished([done("x", canReply: false, answer: nil)], until: Date()))
        #expect(noReply.actions.map(\.id) == [IslandBanner.openAction])
        #expect(noReply.subtitle == "Ready for your next prompt")
    }

    @Test("Several finishes share one banner; a meeting banner has no session")
    func finishedMany() throws {
        let banner = try #require(IslandBanner.finished([done("a"), done("b")], until: Date()))
        #expect(banner.title == "2 sessions finished")
        #expect(IslandBanner.finished([], until: Date()) == nil)
        #expect(self.banner().finishedItemID == nil)
    }
}
