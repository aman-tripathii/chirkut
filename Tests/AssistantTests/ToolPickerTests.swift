import Testing
@testable import Assistant

@Suite("Choosing the few tools a request needs")
struct ToolPickerTests {
    static let all = ["remember", "forget", "front_app", "read_front_window", "read_screen_text", "read_clipboard", "spotlight_search", "recent_files", "current_time", "calendar_events", "open_app", "open_url", "open_file", "copy_to_clipboard", "create_note", "create_reminder", "list_shortcuts", "run_shortcut", "undo_last_action", "ui_snapshot", "ui_click", "ui_type", "ui_press_keys", "weather", "scroll", "move_character", "chirkut_status", "chirkut_setting", "browser_tabs", "browser_snapshot", "browser_read_page", "browser_click", "browser_type"]

    @Test("The right tool is among the few offered", arguments: [
        ("what's the weather today", "weather"), ("remind me to call mom at 5 pm", "create_reminder"), ("open YouTube", "open_url"), ("open WhatsApp", "open_app"),
        ("click the Send button in this window", "ui_click"), ("summarise this page", "browser_read_page"), ("am I free at 4 pm today", "calendar_events"),
        ("make yourself bigger", "chirkut_setting"), ("make the text bigger", "chirkut_setting"), ("remember that I like short answers", "remember"), ("is Claude done yet", "chirkut_status"), ("मौसम कैसा है आज", "weather"), ("YouTube kholo", "open_url"),
        ("mujhe 6 baje yaad dilana ki dawai leni hai", "create_reminder"), ("find my resume file", "spotlight_search"), ("go to github.com", "open_url"),
    ])
    func offers(prompt: String, tool: String) {
        let picked = ToolPicker.pick(for: prompt, from: Self.all)
        #expect(picked.contains(tool), "\(picked)")
        #expect(picked.count <= ToolPicker.limit)
    }

    @Test("Changing something in an app's window offers the UI tools", arguments: [
        "In Suite Desk's Files tab, rename report-old.txt to report-final.txt.",
        "In Suite Desk's note, change buy milk to buy oat milk and keep the other lines as they are.",
        "In Suite Desk's settings, turn off Auto Sync.",
        "edit the subject line in this mail",
        "uncheck the newsletter box",
        "Slack mein status badal do",
        "Settings app में ब्लूटूथ बंद करो",
    ])
    func uiChanges(prompt: String) {
        let picked = ToolPicker.pick(for: prompt, from: Self.all)
        #expect(picked.contains("ui_snapshot") && picked.contains("ui_click") && picked.contains("ui_type"), "\(picked)")
    }

    @Test("Changing Chirkut's own settings does not bring the UI tools", arguments: ["turn off the lyrics", "turn on quiet mode", "change your colour to pink"])
    func ownSettings(prompt: String) {
        let picked = ToolPicker.pick(for: prompt, from: Self.all)
        #expect(picked.contains("chirkut_setting") && !picked.contains("ui_snapshot"), "\(picked)")
    }

    @Test("Small talk and plain questions get no tools", arguments: ["hello, how are you", "thank you", "tell me a short joke", "what is the capital of France", "who wrote Hamlet", "tell me which one is bigger"])
    func none(prompt: String) { #expect(ToolPicker.pick(for: prompt, from: Self.all).isEmpty) }

    @Test("A short follow-up keeps the tools of the request before; a tool unknown here is found by its name")
    func followUp() {
        #expect(ToolPicker.pick(for: "and tomorrow?", from: Self.all, earlier: ["weather"]) == ["weather"])
        #expect(ToolPicker.pick(for: "explain how photosynthesis works in plants and why it matters", from: Self.all, earlier: ["weather"]).isEmpty)
        #expect(ToolPicker.pick(for: "translate this please", from: Self.all + ["translate_text"]).contains("translate_text"))
        // Whole words only: "note" is not in "notebook", "time" is not in "sometimes".
        #expect(!ToolPicker.pick(for: "sometimes I wonder", from: Self.all).contains("current_time"))
    }
}
