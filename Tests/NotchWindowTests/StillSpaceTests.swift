import AppKit
import Testing
@testable import NotchShell

@Suite("The island holds still while desktops slide")
@MainActor
struct StillSpaceTests {
    @Test("A window macOS lists on no desktop is held; one on a desktop is not")
    func held() {
        #expect(StillSpace.isHeld(desktops: []))
        #expect(StillSpace.isHeld(desktops: nil))
        #expect(!StillSpace.isHeld(desktops: [1]))
        #expect(!StillSpace.isHeld(desktops: [1348, 1104, 7]))
    }

    @Test("A window that is not on screen is never moved")
    func hidden() throws {
        guard let space = StillSpace() else { return } // a macOS without the calls: nothing to hold with
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 2, height: 2), styleMask: .borderless, backing: .buffered, defer: true)
        #expect(!space.hold(window))
    }

    /// Not on GitHub's test Macs: their window server is not a signed-in user's, and the calls are private.
    @Test("The island's real window leaves every desktop, stays on screen, and stays held after a resize and a re-show",
          .enabled(if: ProcessInfo.processInfo.environment["CI"] == nil))
    func holdsThePanel() throws {
        guard let space = StillSpace() else { return }
        // Two clear points in a corner, so nothing is seen while the test runs.
        let panel = NotchPanel(contentRect: CGRect(x: 40, y: 40, width: 2, height: 2))
        panel.ignoresMouseEvents = true
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        // The window server places a new window a moment after it is shown.
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        #expect(!space.holds(panel), "a new window starts on the desktops")
        #expect(space.hold(panel))
        #expect(space.holds(panel) && onScreen(panel))
        panel.setFrame(CGRect(x: 44, y: 44, width: 3, height: 3), display: true)
        #expect(space.holds(panel) && onScreen(panel))
        panel.orderOut(nil)
        panel.orderFrontRegardless()
        #expect(space.hold(panel) && onScreen(panel))
    }

    private func onScreen(_ window: NSWindow) -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.contains { ($0[kCGWindowNumber as String] as? Int) == window.windowNumber }
    }
}
