import Foundation
import Testing
@testable import Assistant

@Suite("A job started by voice says its progress, briefly and seldom")
@MainActor
struct JobProgressVoiceTests {
    @Test("An action's card text becomes a few spoken words", arguments: [
        ("Click the button \u{201C}Save Draft\u{201D} in Suite Desk", "Clicked Save Draft."),
        ("Click the tab \u{201C}Settings\u{201D} in Suite Desk", "Clicked Settings."),
        ("Replace the text of the text field \u{201C}To\u{201D} in Suite Desk: \u{201C}ravi@example.com\u{201D}", "Filled in To."),
        ("Choose Desk > Archive All in Suite Desk", "Chose Archive All."),
        ("Type 250*12= in Calculator", "Typed in Calculator."),
        ("Open Safari", "Opened Safari."),
        ("New reminder \u{201C}Pay rent\u{201D}", "One more step done."),
        ("Click the checkbox \u{201C}A label much longer than anyone would want to hear read out loud\u{201D} in Suite Desk",
         "Clicked A label much longer than…"),
    ])
    func spoken(summary: String, line: String) {
        #expect(JobProgressVoice.spoken(summary) == line)
    }

    @Test("At most one line every 20 seconds, counting the read-back; failures are not said")
    func spacing() {
        let start = Date(timeIntervalSince1970: 1_000)
        var progress = JobProgressVoice(started: start)
        let click = "Click the button \u{201C}Save Draft\u{201D} in Suite Desk"
        #expect(progress.line(for: click, ok: true, at: start.addingTimeInterval(5)) == nil, "too soon after the read-back")
        #expect(progress.line(for: click, ok: false, at: start.addingTimeInterval(25)) == nil, "a failed action is not said")
        #expect(progress.line(for: click, ok: true, at: start.addingTimeInterval(25)) == "Clicked Save Draft.")
        #expect(progress.line(for: click, ok: true, at: start.addingTimeInterval(40)) == nil)
        #expect(progress.line(for: click, ok: true, at: start.addingTimeInterval(46)) == "Clicked Save Draft.")
    }
    // That a job reports its actions is tested in SkillsTests (jobReportsActions), with that suite's job set-up.
}
