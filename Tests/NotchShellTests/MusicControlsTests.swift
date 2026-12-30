import Foundation
import Testing
@testable import NotchShell

@Suite("Music controls")
@MainActor
struct MusicControlsTests {
    private let song = IslandMedia(title: "S", subtitle: "A", isPlaying: true, appBundleID: nil)

    @Test("A swipe skips once, and only when it is clearly sideways")
    func swipes() {
        var swipe = SwipeSkip()
        #expect(swipe.move(-30, 2, .began) == nil)
        #expect(swipe.move(-40, 2, .moved) == .next)
        #expect(swipe.move(-90, 0, .moved) == nil && swipe.move(0, 0, .ended) == nil)
        #expect(swipe.move(80, 5, .began) == .previous)
        // Scrolling up and down, a small twitch, and a back-and-forth do nothing.
        #expect(swipe.move(70, 60, .began) == nil)
        #expect(swipe.move(20, 0, .began) == nil && swipe.move(20, 0, .ended) == nil && swipe.move(30, 0, .moved) == nil)
        #expect(swipe.move(50, 0, .began) == nil && swipe.move(-50, 0, .moved) == nil)
    }

    @Test("Dragging the volume sends it live, inside 0 to 1, and lets go cleanly")
    func volume() {
        let controller = NotchController()
        var sent: [IslandSound.Order] = []
        controller.onSound = { sent.append($0) }
        controller.dragVolume(0.4); controller.dragVolume(0.4); controller.dragVolume(1.3); controller.dragVolume(nil)
        #expect(sent == [.volume(0.4), .volume(1)] && controller.state.volumeDrag == nil)
    }

    @Test("Picking an output closes the list; leaving the tab does too")
    func outputs() {
        let controller = NotchController()
        var sent: [IslandSound.Order] = []
        controller.onSound = { sent.append($0) }
        controller.pickOutput(nil)
        #expect(controller.state.choosingOutput && sent.isEmpty)
        controller.pickOutput(7)
        #expect(!controller.state.choosingOutput && sent == [.output(7)])
        controller.pickOutput(nil); controller.pickOutput(nil)
        #expect(!controller.state.choosingOutput)
        controller.pickOutput(nil); controller.selectTab(.home)
        #expect(!controller.state.choosingOutput)
    }

    @Test("The island grows for the row of outputs and the second player, only with something on")
    func size() {
        func height(_ content: NotchLayout.Content) -> CGFloat { NotchLayout.openSize(content, restingHeight: 37, appearance: IslandAppearance()).height }
        let plain = height(.init(tab: .music, hasMedia: true))
        #expect(height(.init(tab: .music, hasMedia: true, choosesOutput: true)) >= plain + NotchLayout.outputRowHeight)
        #expect(height(.init(tab: .music, hasMedia: true, choosesOutput: true, hasSecondMedia: true)) 
            >= plain + NotchLayout.outputRowHeight + NotchLayout.secondPlayerHeight)
        #expect(height(.init(tab: .music, choosesOutput: true)) == height(.init(tab: .music)))
    }
}
