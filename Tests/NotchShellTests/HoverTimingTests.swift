import CoreGraphics
import Foundation
import Testing
@testable import NotchShell

@Suite("Hover timing and fullscreen")
@MainActor
struct HoverTimingTests {
    private func fast() {
        NotchController.hoverOpenDelay = .milliseconds(40)
        NotchController.hoverCloseDelay = .milliseconds(80)
    }

    /// Looks for `mode` up to 250 times, 20 ms apart. It counts looks, not seconds: the mascot's
    /// tests can fill every worker thread for longer than any sensible time limit, and then the
    /// island's own timers are as late as this one.
    private func reaches(_ mode: NotchState.Mode, _ controller: NotchController) async -> Bool {
        for _ in 0..<250 where controller.state.mode != mode {
            try? await Task.sleep(for: .milliseconds(20))
        }
        return controller.state.mode == mode
    }

    @Test("Opens after the dwell, not before; a quick pass does not open it")
    func dwell() async {
        fast()
        let controller = NotchController()
        controller.setHovering(true)
        #expect(controller.state.mode == .resting)
        #expect(await reaches(.expanded, controller))

        let passing = NotchController()
        passing.setHovering(true)
        passing.setHovering(false)
        try? await Task.sleep(for: .milliseconds(120))
        #expect(passing.state.mode == .resting)
    }

    @Test("Closes only after the grace period; coming back in time keeps it open")
    func grace() async {
        fast()
        let controller = NotchController()
        controller.setHovering(true)
        #expect(await reaches(.expanded, controller))
        controller.setHovering(false)
        #expect(controller.state.mode == .expanded)
        controller.setHovering(true)
        try? await Task.sleep(for: .milliseconds(160))
        #expect(controller.state.mode == .expanded, "came back within the grace period")
        controller.setHovering(false)
        #expect(await reaches(.resting, controller))
    }

    @Test("Over a fullscreen app, hover does not open it")
    func fullscreenBlocksHover() async {
        fast()
        let controller = NotchController()
        controller.state.fullscreen = true
        controller.setHovering(true)
        try? await Task.sleep(for: .milliseconds(120))
        #expect(controller.state.mode == .resting)
    }

    @Test("Fullscreen means the front app's normal window exactly covers the screen")
    func detector() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let full = FullscreenDetector.Window(ownerPID: 7, layer: 0, bounds: screen)
        let windowed = FullscreenDetector.Window(ownerPID: 7, layer: 0, bounds: CGRect(x: 0, y: 38, width: 1512, height: 944))
        let otherApp = FullscreenDetector.Window(ownerPID: 9, layer: 0, bounds: screen)
        let overlay = FullscreenDetector.Window(ownerPID: 7, layer: 25, bounds: screen)
        #expect(FullscreenDetector.isFullscreen(windows: [windowed, full], frontPID: 7, screenBounds: screen))
        #expect(!FullscreenDetector.isFullscreen(windows: [windowed, otherApp, overlay], frontPID: 7, screenBounds: screen))
    }
}
