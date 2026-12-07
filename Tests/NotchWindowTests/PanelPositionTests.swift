import AppKit
import Testing
@testable import NotchShell

@Suite("The island's window stays at the top")
@MainActor
struct PanelPositionTests {
    @Test("macOS's keep-below-the-menu-bar rule does not move it")
    func unconstrained() throws {
        let screen = try #require(NSScreen.screens.first)
        let frame = CGRect(x: screen.frame.midX - 150, y: screen.frame.maxY - 60, width: 300, height: 60)
        #expect(NotchPanel(contentRect: frame).constrainFrameRect(frame, to: screen) == frame)
    }

    @Test("A drop by the menu bar's height is noticed; rounding is not")
    func offset() {
        #expect(NotchController.offset(windowTop: 33, targetTop: 0) == 33)
        #expect(NotchController.offset(windowTop: 0.5, targetTop: 0) == nil)
        #expect(NotchController.offset(windowTop: -1440, targetTop: -1440) == nil, "a display above the main one")
    }
}
