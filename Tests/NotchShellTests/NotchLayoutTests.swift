import CoreGraphics
import Foundation
import Testing
@testable import NotchShell

/// docs/NOTCH-V3.md, Shell: the open island's size follows what it shows.
@Suite("Notch layout")
@MainActor
struct NotchLayoutTests {
    private let band: CGFloat = 37

    @Test("No agents is a small island, a request is a wide one")
    func agentsSizes() {
        let empty = NotchLayout.openSize(.init(tab: .agents, agents: .empty), restingHeight: band)
        let prompt = NotchLayout.openSize(.init(tab: .agents, agents: .prompt(cardHeight: 113, wide: false, columnHeight: 81)), restingHeight: band)
        #expect(empty.width < prompt.width)
        #expect(empty.height < prompt.height)
        #expect(empty.height < 170)
    }

    @Test("Rows grow the list up to five, then it stops")
    func listGrows() {
        func size(_ rows: Int) -> CGSize {
            NotchLayout.openSize(.init(tab: .agents, agents: .list(rows: rows, stepLines: 0, doneLines: 0, replying: false)),
                                 restingHeight: band)
        }
        #expect(size(1).height < size(3).height)
        #expect(size(5) == size(9))
    }

    @Test("Music is its own size, smaller when nothing plays; a banner adds its row")
    func musicAndBanner() {
        let playing = NotchLayout.openSize(.init(tab: .music, hasMedia: true), restingHeight: band)
        let idle = NotchLayout.openSize(.init(tab: .music), restingHeight: band)
        #expect(idle.width < playing.width && idle.height < playing.height)
        let banner = NotchLayout.openSize(.init(tab: .music, hasMedia: true, hasBanner: true), restingHeight: band)
        #expect(banner.height > playing.height + 50, "the banner row, scaled with the text size")
    }

    @Test("The state picks the layout: a waiting prompt wins over the list")
    func stateContent() {
        let controller = NotchController()
        controller.setItems([IslandItem(id: "a", title: "a", detail: nil, status: .working, since: Date(), steps: ["x", "y"])])
        #expect(controller.state.openContent.agents == .list(rows: 1, stepLines: 2, doneLines: 0, replying: false))
        controller.state.prompts = [IslandPrompt(id: "p", title: "a", headline: "Run command", body: "ls", actions: [])]
        #expect(controller.state.openContent.agents == .prompt(cardHeight: 113, wide: false, columnHeight: 103))
    }

    @Test("A finished session keeps room for Reply only when it can take one, and none without steps")
    func doneRoom() {
        let controller = NotchController()
        func height(steps: [String], canReply: Bool) -> CGFloat {
            controller.setItems([IslandItem(id: "w", title: "w", detail: nil, status: .working, since: Date()),
                                 IslandItem(id: "a", title: "a", detail: nil, status: .done, since: Date(), canReply: canReply, steps: steps)])
            return NotchLayout.openSize(controller.state.openContent, restingHeight: band).height
        }
        #expect(height(steps: ["x"], canReply: true) > height(steps: ["x"], canReply: false) + 15)
        #expect(height(steps: ["x"], canReply: false) > height(steps: [], canReply: false) + 30)
    }

    @Test("A request's height follows the taller of its card and its step list")
    func promptHeight() {
        #expect(NotchLayout.bodyLines("npm test") == 1)
        #expect(NotchLayout.bodyLines(String(repeating: "x", count: 80)) == 3)
        #expect(NotchLayout.bodyLines("a\nb") == 2)
        func height(card: CGFloat, column: CGFloat) -> CGFloat {
            NotchLayout.openSize(.init(tab: .agents, agents: .prompt(cardHeight: card, wide: false, columnHeight: column)),
                                 restingHeight: band).height
        }
        #expect(height(card: 113, column: 81) == height(card: 113, column: 100))
        #expect(height(card: 113, column: 200) > height(card: 113, column: 81))
    }

    @Test("At rest with nothing to show the island is the cutout itself, with no shoulders")
    func resting() {
        let state = NotchState()
        #expect(state.islandShoulder == 0)
        #expect(state.islandSize == NotchGeometry.pillSize)
    }
}
