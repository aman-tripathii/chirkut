import Testing
@testable import NotchShell

@Suite("Show in Dock")
struct DockPresenceTests {
    @Test("In the Dock when chosen, or while Settings is open; a menu-bar app otherwise")
    func presence() {
        #expect(DockPresence.isRegular(showInDock: true, settingsOpen: false))
        #expect(DockPresence.isRegular(showInDock: false, settingsOpen: true))
        #expect(DockPresence.isRegular(showInDock: true, settingsOpen: true))
        #expect(!DockPresence.isRegular(showInDock: false, settingsOpen: false))
    }
}
