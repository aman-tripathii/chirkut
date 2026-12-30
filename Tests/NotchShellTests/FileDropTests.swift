import AppKit
import Testing
@testable import NotchShell

@Suite("Files dragged onto the notch", .serialized)
@MainActor
struct FileDropTests {
    @Test("It opens on the shelf, and goes back to what it showed when the files leave")
    func leaves() async throws {
        let controller = NotchController()
        controller.selectTab(.music)
        #expect(!controller.drag(.entered))                  // nobody takes files yet
        controller.onFiles = { _ in true }
        #expect(controller.drag(.entered))
        #expect(controller.state.isDropping && controller.state.selectedTab == .shelf && controller.state.mode == .expanded)
        _ = controller.drag(.left)
        _ = controller.drag(.entered)                        // back within the grace period
        try await Task.sleep(for: NotchController.dropGrace + .milliseconds(200))
        #expect(controller.state.isDropping)
        _ = controller.drag(.left)
        try await Task.sleep(for: NotchController.dropGrace + .milliseconds(300))
        #expect(!controller.state.isDropping && controller.state.selectedTab == .music && controller.state.mode == .resting)
    }

    @Test("Dropped files reach the app, and the shelf stays open")
    func drops() {
        let controller = NotchController()
        var taken = 0
        controller.onFiles = { _ in taken += 1; return taken == 1 }
        let board = NSPasteboard(name: .init("chirkut-drop-test")); defer { board.releaseGlobally() }
        _ = controller.drag(.entered)
        #expect(controller.drag(.dropped(board)) && taken == 1)
        #expect(!controller.state.isDropping && controller.state.pinnedOpen && controller.state.selectedTab == .shelf)
        #expect(!controller.drag(.dropped(board)))           // nothing it could use
    }

    @Test("A hidden shelf takes nothing")
    func hidden() {
        defer { UserDefaults.standard.removeObject(forKey: NotchController.hiddenTabsKey) }
        let controller = NotchController()
        controller.onFiles = { _ in true }
        controller.setTab(.shelf, visible: false)
        #expect(!controller.drag(.entered) && !controller.state.isDropping)
    }

    @Test("The panel itself is the drop target AppKit asks")
    func panel() {
        let panel = NotchPanel(contentRect: CGRect(x: 0, y: 0, width: 100, height: 40))
        for selector in ["draggingEntered:", "draggingUpdated:", "draggingExited:", "draggingEnded:", "prepareForDragOperation:", "performDragOperation:"] {
            #expect(panel.responds(to: Selector((selector))), "\(selector)")
        }
    }
}
