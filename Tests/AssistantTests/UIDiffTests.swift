import ApplicationServices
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

    @Test("Selecting a row is said in words, both ways")
    func rowSelection() {
        let plain = [Seen(kind: "row", label: "report-old.txt", value: nil)], picked = [Seen(kind: "row", label: "report-old.txt", value: "selected")]
        #expect(UIDiff.describe(before: plain, after: picked) == "Changed: row \u{201C}report-old.txt\u{201D} now selected.")
        #expect(UIDiff.describe(before: picked, after: plain) == "Changed: row \u{201C}report-old.txt\u{201D} no longer selected.")
    }

    @Test("A click that changed nothing says it probably did not work, and what it may need first")
    func nothingChanged() {
        #expect(UIClickTool.nothingChanged.contains("probably did not work") && UIClickTool.nothingChanged.contains("selected"))
        // A pressed button that changed nothing visible (Save, Submit, Star) is not called a failure, and not pressed again.
        let saved = UIClickTool.noChangeText(kind: "button", pressed: true, rowHint: "")
        #expect(saved.contains("do not press it again") && !saved.contains("probably did not work"))
        // A button that needs a row first (Rename with none selected) keeps the warning and its hint.
        let rename = UIClickTool.noChangeText(kind: "button", pressed: true, rowHint: " No row is selected (rows: “a.txt”): click the row it is for first, then click this again.")
        #expect(rename.contains("probably did not work") && rename.hasSuffix("then click this again."))
        // A tab, or a control clicked by pointer, keeps the warning.
        #expect(UIClickTool.noChangeText(kind: "tab", pressed: true, rowHint: "").contains("probably did not work"))
        // A tab that was already open says so; an "on" checkbox that did not toggle is still a failure.
        #expect(UIClickTool.noChangeText(kind: "tab", pressed: true, rowHint: "", wasOn: true) == UIClickTool.alreadyOpen)
        #expect(UIClickTool.noChangeText(kind: "checkbox", pressed: true, rowHint: "", wasOn: true).contains("probably did not work"))
        #expect(UIClickTool.noChangeText(kind: "button", pressed: false, rowHint: "").contains("probably did not work"))
    }

    @Test("After a click that did nothing, rows with none selected are named; a selected row or no rows says nothing")
    func noneSelected() {
        let rows = [Seen(kind: "row", label: "report-old.txt", value: nil), Seen(kind: "row", label: "budget.xlsx", value: nil), Seen(kind: "button", label: "Rename", value: nil)]
        let said = UIClickTool.noneSelected(rows)
        #expect(said.contains("No row is selected") && said.contains("\u{201C}report-old.txt\u{201D}") && !said.contains("Rename"))
        #expect(UIClickTool.noneSelected([Seen(kind: "row", label: "report-old.txt", value: "selected")] + rows.dropFirst()) == "")
        #expect(UIClickTool.noneSelected([Seen(kind: "button", label: "Rename", value: nil)]) == "")
    }

    @Test("A long value says it was cut, so a cut line is not taken for one half typed")
    func cut() {
        #expect(UIDiff.shown("Groceries\nbuy milk\ncall the plumber\nbuy bread") == "Groceries\nbuy milk\ncall the plumber\nbuy bread")
        #expect(UIDiff.shown(String(repeating: "a", count: 300)).hasSuffix("a\u{2026} (cut here, 300 characters in all)"))
    }

    @Test("A line break written as a backslash and an n is one, in a text area only, and never in a path or code")
    func lineBreaks() {
        let area = kAXTextAreaRole as String
        #expect(UITypeTool.lines(#"\nbuy bread"#, role: area) == "\nbuy bread")
        #expect(UITypeTool.lines(#"\nbuy bread"#, role: kAXTextFieldRole as String) == #"\nbuy bread"#)
        for kept in [#"C:\new"#, #"\d+\n"#, "plain"] { #expect(UITypeTool.lines(kept, role: area) == kept) }
    }

    @Test("After typing it is told what the field holds, and when its words ran into the ones before")
    func holds() {
        let joined = UITypeTool.holds("call the plumberbuy bread", typed: "buy bread", inserted: true, isArea: true)
        #expect(joined.contains("now holds: \u{201C}call the plumberbuy bread\u{201D}") && joined.contains("joined the words before it"))
        #expect(!UITypeTool.holds("call the plumber\nbuy bread", typed: "buy bread", inserted: true, isArea: true).contains("joined"))
        #expect(!UITypeTool.holds("buy bread", typed: "buy bread", inserted: false, isArea: true).contains("joined"))
        #expect(UITypeTool.holds(nil, typed: "x", inserted: true, isArea: true) == "")
    }
}
