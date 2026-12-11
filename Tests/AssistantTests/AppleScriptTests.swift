import Foundation
import Testing
@testable import Assistant

/// Scripts run off the main thread since the Reminders permission dialog froze the notch (2026-12-11).
@Suite("AppleScript runner")
struct AppleScriptTests {
    @Test("A script's result comes back, and a failing script throws with its message")
    func runs() async throws {
        #expect(try await runAppleScript("return 2 + 2", app: "Test") == "4")
        await #expect(throws: ToolFailure.self) { try await runAppleScript("error \"nope\" number 42", app: "Test") }
    }

    @Test("Not allowed (-1743) says where to allow it; other errors keep the app's own words")
    func failures() {
        let denied = appleScriptFailure("36:80: execution error: Not authorised to send Apple events to Reminders. (-1743)", app: "Reminders")
        #expect(denied.localizedDescription.contains("Automation"))
        let other = appleScriptFailure("0:5: execution error: Notes got an error: Can’t make note. (-2710)", app: "Notes")
        #expect(other.localizedDescription.hasPrefix("Notes refused: Notes got an error"))
    }
}
