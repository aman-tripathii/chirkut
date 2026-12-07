import Testing
@testable import NotchShell

@Suite("Dragging the song's bar")
@MainActor
struct ScrubTests {
    private func playing() -> (NotchController, () -> [Double]) {
        let controller = NotchController()
        controller.setMedia(IslandMedia(title: "Song", subtitle: "A", isPlaying: true, appBundleID: nil, position: 10, duration: 200))
        final class Box { var seeks: [Double] = [] }
        let box = Box()
        controller.onSeek = { box.seeks.append($0) }
        controller.state.selectedTab = .music
        return (controller, { box.seeks })
    }

    @Test("Letting go seeks once, to the pointer, and never past either end")
    func seeks() {
        let (controller, seeks) = playing()
        controller.setScrub(0.25)
        controller.setScrub(0.5)
        #expect(seeks().isEmpty, "nothing moves while dragging")
        #expect(controller.state.mode == .expanded, "stays open while the pointer drags outside")
        controller.finishScrub()
        controller.finishScrub()
        #expect(seeks() == [100])
        #expect(controller.state.mode == .resting)
        controller.setScrub(1.7)
        controller.finishScrub()
        #expect(seeks() == [100, 200])
    }

    @Test("Leaving the Music tab drops the drag")
    func dropped() {
        let (controller, seeks) = playing()
        controller.setScrub(0.5)
        controller.selectTab(.home)
        controller.finishScrub()
        #expect(seeks().isEmpty)
    }
}
