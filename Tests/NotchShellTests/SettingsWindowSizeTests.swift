import CoreGraphics
import Testing
@testable import NotchShell

@Suite("Settings window size")
struct SettingsWindowSizeTests {
    @Test("A large screen gets the size it was drawn at, centred")
    func large() {
        let visible = CGRect(x: 0, y: 0, width: 1728, height: 1084)
        let frame = SettingsWindowSize.frame(in: visible)
        #expect(frame.size == SettingsWindowSize.ideal)
        #expect(frame.midX == visible.midX && frame.midY == visible.midY)
    }

    @Test("A small laptop screen gets a shorter window that leaves room around it")
    func small() {
        // 13-inch MacBook Air at 1280 x 800, below the menu bar and above the Dock.
        let visible = CGRect(x: 0, y: 70, width: 1280, height: 700)
        let frame = SettingsWindowSize.frame(in: visible)
        #expect(frame.height == 560 && frame.width == 1080)
        #expect(visible.contains(frame))
    }

    @Test("A screen smaller than the minimum gets the whole screen, never more")
    func tiny() {
        let visible = CGRect(x: 0, y: 0, width: 640, height: 500)
        #expect(SettingsWindowSize.frame(in: visible) == visible)
    }

    @Test("A frame the user left is kept when it fits, and pulled back onto a smaller screen")
    func saved() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 870)
        let kept = CGRect(x: 100, y: 50, width: 1200, height: 800)
        #expect(SettingsWindowSize.frame(in: visible, saved: kept) == kept)
        // Saved on a big display, now opened on the laptop alone.
        let big = CGRect(x: 600, y: 200, width: 1400, height: 1000)
        let moved = SettingsWindowSize.frame(in: visible, saved: big)
        #expect(visible.contains(moved))
        #expect(moved.size == CGSize(width: 1400, height: 870))
    }
}
