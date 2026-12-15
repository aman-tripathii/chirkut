import Foundation
import Testing
@testable import Assistant

@Suite("What changed after an action")
struct UIDiffTests {
    typealias Seen = UIDiff.Seen
    let mail = [Seen(kind: "radio button", label: "Mail", value: "on"), Seen(kind: "radio button", label: "Settings", value: "off"),
                Seen(kind: "text field", label: "To", value: "")]

    @Test("A tab switch names what appeared, what went away, and the tab that changed")
    func tabSwitch() throws {
        let settings = [Seen(kind: "radio button", label: "Mail", value: "off"), Seen(kind: "radio button", label: "Settings", value: "on"),
                        Seen(kind: "checkbox", label: "Auto Sync", value: "on"), Seen(kind: "checkbox", label: "Show Badges", value: "off")]
        let text = try #require(UIDiff.describe(before: mail, after: settings))
        #expect(text.contains("radio button \u{201C}Settings\u{201D} off \u{2192} on"))
        #expect(text.contains("Now showing: checkbox \u{201C}Auto Sync\u{201D} = on, checkbox \u{201C}Show Badges\u{201D} = off."))
        #expect(text.contains("1 control went away."))
    }

    @Test("A checkbox turned off is said plainly; nothing changed is nil")
    func toggles() {
        let before = [Seen(kind: "checkbox", label: "Auto Sync", value: "on")]
        #expect(UIDiff.describe(before: before, after: [Seen(kind: "checkbox", label: "Auto Sync", value: "off")]) == "Changed: checkbox \u{201C}Auto Sync\u{201D} on \u{2192} off.")
        #expect(UIDiff.describe(before: before, after: before) == nil)
    }
}
