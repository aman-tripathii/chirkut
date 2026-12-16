import Foundation
import Testing
@testable import Assistant

@Suite("Which actions still ask")
struct CommitGateTests {
    func asks(_ tool: String, _ detail: String) -> Bool { CommitGate.needsAsking(tool: tool, detail: detail) }

    @Test("Ordinary steps run without asking")
    func ordinary() {
        #expect(!asks("ui_click", "Click the tab “Settings” in Suite Desk"))
        #expect(!asks("ui_click", "Click the checkbox “Auto Sync” in Suite Desk"))
        #expect(!asks("ui_type", "Type into the text field “To” in Mail: “send this to ravi”"))   // typing is not sending
        #expect(!asks("ui_menu_choose", "Choose Desk > Archive All in Suite Desk"))
        #expect(!asks("create_note", "New note “Groceries”"))
        #expect(!asks("compose_email", "New email to ravi@example.com: “Lunch”"))
        #expect(!asks("ui_press_keys", "Press ↩ in Suite Desk"))
        #expect(!asks("ui_click", "Click the button “Postpone” in Calendar"))    // whole words only
    }

    @Test("Steps that cannot be taken back ask")
    func committing() {
        #expect(asks("ui_click", "Click the button “Send” in Mail"))
        #expect(asks("click_text", "Click “Place order” in Safari"))
        #expect(asks("ui_menu_choose", "Choose File > Move to Trash in Finder"))
        #expect(asks("browser_click", "Click the button “Pay now” on shop.example.com"))
        #expect(asks("ui_press_keys", "Press ↩ in WhatsApp"))
        #expect(asks("ui_press_keys", "Press ⌘↩ in Notes"))
        #expect(asks("ui_drag", "Drag the file “old.txt” onto “Trash”"))
        #expect(asks("ui_click", "Click the button “भेजें” in WhatsApp"))
    }

    @Test("Shortcuts and tools it does not know ask")
    func unknown() {
        #expect(asks("run_shortcut", "Run the shortcut “Morning”"))
        #expect(asks("some_new_tool", "Do something"))
        #expect(CommitGate.tool(fromTitle: "Ui menu choose") == "ui_menu_choose")
    }
}
