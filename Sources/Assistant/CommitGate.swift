import Foundation

/// Which actions still need the person's Allow (Phase 4, the owner's choice, 2026-12-16): only those that cannot be
/// taken back. Clicks, typing, tabs, notes and reminders run on their own with the overlay's outline and Stop; sending,
/// deleting, submitting, paying, buying and running a Shortcut ask first. A tool this list does not know asks too.
public enum CommitGate {
    /// Settings, Assistant: "Ask before every action". Off by default (the owner's choice).
    public static let askEveryKey = "assistant.askEveryAction"

    /// Actions that are safe to take without asking: undoable, or harmless if wrong, unless what they press says otherwise.
    static let lowRisk: Set<String> = [
        "ui_click", "ui_type", "ui_press_keys", "ui_menu_choose", "click_text", "ui_drag", "ui_hover", "scroll", "click_at",
        "browser_click", "browser_type", "create_note", "create_reminder", "copy_to_clipboard", "open_app", "open_url",
        "open_file", "compose_email", "undo_last_action", "music_control", "move_character", "chirkut_setting",
        "http_request", "shelf_move", "shelf_rename", "shelf_zip", "shelf_convert", "bring_back",
    ]

    /// Words on a control that commit something (English and the Hindi a Hindi interface shows).
    static let committing = [
        "send", "delete", "remove", "trash", "bin", "erase", "discard", "submit", "pay", "buy", "purchase", "checkout",
        "check out", "place order", "order now", "confirm", "transfer", "publish", "post", "unsubscribe", "uninstall",
        "empty", "format", "reset", "sign out", "log out", "share", "book now", "reply all",
        "भेजें", "भेजो", "हटाएं", "हटाओ", "मिटाएं", "भुगतान", "खरीदें",
    ]

    /// Apps where Return sends what was typed.
    static let messaging = ["messages", "whatsapp", "slack", "telegram", "discord", "mail", "signal", "teams", "messenger", "outlook", "gmail"]

    /// The tool's name from the title the approval asks with ("Ui click" → "ui_click").
    public static func tool(fromTitle title: String) -> String {
        title.lowercased().replacingOccurrences(of: " ", with: "_")
    }

    /// Whether this action needs Allow. `detail` is the action's summary ("Click the button “Send” in Mail").
    public static func needsAsking(tool: String, detail: String) -> Bool {
        guard lowRisk.contains(tool) else { return true }
        let text = detail.lowercased()
        func says(_ word: String) -> Bool {
            guard word.unicodeScalars.allSatisfy(\.isASCII) else { return text.contains(word) }
            return text.range(of: "(?<![a-z])" + NSRegularExpression.escapedPattern(for: word) + "(?![a-z])", options: .regularExpression) != nil
        }
        switch tool {
        case "ui_type", "browser_type", "scroll", "ui_hover", "create_note", "create_reminder", "copy_to_clipboard", "open_app",
             "open_file", "compose_email", "undo_last_action", "music_control", "move_character", "chirkut_setting",
             "shelf_move", "shelf_rename", "shelf_zip", "shelf_convert", "bring_back":
            // Typing and these are undoable or harmless; a draft email is not sent.
            return false
        case "ui_press_keys":
            // Return in a chat or mail app sends; ⌘Return sends in most apps; ⌘⌫ deletes (Finder moves to the Trash).
            let keys = text
            if keys.contains("⌘↩") || keys.contains("⌘⌫") || keys.contains("cmd+return") || keys.contains("cmd+delete") { return true }
            if keys.contains("↩") || keys.contains("return") || keys.contains("enter") { return messaging.contains(where: says) }
            return false
        case "http_request":
            // A GET to an allowed API reads; any other method may change something on the other side.
            return !text.hasPrefix("read ")
        case "ui_drag":
            return ["trash", "bin"].contains(where: says)
        case "open_url":
            // Opening a page is harmless; a link that pays or unsubscribes is not just a page.
            return ["pay", "checkout", "unsubscribe"].contains(where: says)
        default:
            // ui_click, click_text, ui_menu_choose, browser_click: what is pressed decides.
            return committing.contains(where: says)
        }
    }
}
