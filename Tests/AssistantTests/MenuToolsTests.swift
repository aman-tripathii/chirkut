import Foundation
import Testing
@testable import Assistant

@Suite("The menu bar")
struct MenuToolsTests {
    @Test("A path is menu and item, with any arrow between them")
    func path() {
        #expect(MenuBar.path("Desk > Archive All") == ["Desk", "Archive All"])
        #expect(MenuBar.path("File › Export › PDF") == ["File", "Export", "PDF"])
        #expect(MenuBar.path(" Edit→Copy ") == ["Edit", "Copy"])
        #expect(MenuBar.path("Copy").count == 1)
    }

    @Test("Commands that end the session or the app are never offered or chosen")
    func refused() {
        #expect(MenuBar.isRefused("Quit Suite Desk") && MenuBar.isRefused("Log Out Aman…") && MenuBar.isRefused("Force Quit…"))
        #expect(!MenuBar.isRefused("Archive All") && !MenuBar.isRefused("Close Window"))
    }

    @Test("Shortcut glyphs follow the menu's own order")
    func glyphs() {
        #expect(MenuBar.glyphs(modifiers: 0) == "⌘")
        #expect(MenuBar.glyphs(modifiers: 1) == "⇧⌘")
        #expect(MenuBar.glyphs(modifiers: 1 | 2 | 4) == "⌃⌥⇧⌘")
        #expect(MenuBar.glyphs(modifiers: 8) == "")
    }
}
