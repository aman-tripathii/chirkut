import Foundation

// A small on-device model picks the right tool from four and the wrong one from thirty
// (docs/research/on-device-voice-agent-stack.md; measured here too). So a local brain is sent only
// the tools a request could need, chosen by plain word matching: no model, no wait.
public enum ToolPicker {
    /// Most tools sent for one request.
    public static let limit = 8

    /// Tools that only make sense together.
    static let groups: [[String]] = [
        ["ui_snapshot", "ui_click", "ui_type", "ui_press_keys", "click_text", "ui_drag", "ui_hover", "look_at_window", "click_at"],
        ["ui_menus", "ui_menu_choose"],
        ["browser_tabs", "browser_snapshot", "browser_read_page", "browser_click", "browser_type"],
        ["open_app", "open_url"],
        ["list_shortcuts", "run_shortcut"],
        ["web_search", "read_web_page"],
    ]

    /// Words that point at a tool, in English, Hinglish and Hindi. Latin words match whole words
    /// (a trailing * also matches longer ones); others match anywhere.
    static let hints: [String: [String]] = [
        "weather": ["weather", "temperature", "rain*", "forecast", "humid*", "sunny", "hot", "cold", "outside", "umbrella", "mausam", "baarish", "barish", "garmi", "thand", "मौसम", "बारिश", "तापमान"],
        "web_search": ["search the web", "search online", "google it", "look up", "look it up", "latest", "news", "today's", "this week", "price*", "cost of", "score*", "result*", "who won", "released", "release date", "stock", "khabar", "taaza", "aaj ka", "kitne ka", "ख़बर", "खबर", "ताज़ा", "कीमत"],
        "read_web_page": ["http", "https", "www", "link", "this url", "article at", "read this page", "read the page"],
        "wikipedia": ["wikipedia", "who is", "who was", "what is", "history of", "tell me about", "kaun hai", "kaun tha", "kya hai", "कौन है", "क्या है"],
        "calendar_events": ["calendar", "meeting*", "schedule*", "event*", "appointment*", "free at", "am i free", "busy", "कैलेंडर", "मीटिंग"],
        "create_reminder": ["remind*", "yaad dila*", "yaad kara*", "याद दिला", "रिमाइंड"],
        "compose_email": ["email", "e-mail", "mail", "send it", "send this", "draft"],
        "create_note": ["note", "notes", "jot", "write down", "likh lo", "नोट"],
        "open_app": ["open", "launch", "start", "kholo", "khol do", "chalu", "खोलो", "खोल"],
        "open_url": ["open", "go to", "website", "site", "link", "url", "youtube", "google", "github", "kholo", "खोलो", ".com", ".in", ".org"],
        "open_file": ["open the file", "open my file", "open file", "open the folder", "open folder", "open the document"],
        "spotlight_search": ["find", "search for", "look for", "where is", "where's", "file", "files", "folder", "document*", "pdf", "resume", "dhundo", "dhoondo", "ढूंढ", "फ़ाइल"],
        "recent_files": ["recent*", "worked on", "last opened", "file", "files"],
        "read_clipboard": ["clipboard", "copied", "did i copy", "paste"],
        "clipboard_history": ["clipboard", "copied", "i copy", "copy kiya*", "कॉपी"],
        "copy_to_clipboard": ["clipboard", "copy"],
        "shelf_read": ["shelf"], "shelf_move": ["shelf"], "shelf_rename": ["shelf"], "shelf_zip": ["shelf"], "shelf_convert": ["shelf"], "shelf_trash": ["shelf"],
        "current_time": ["time", "date", "what day", "baje", "samay", "tareekh", "समय", "तारीख", "बजे"],
        "front_app": ["which app", "what app", "app am i", "front app", "this app"],
        "read_front_window": ["screen", "window", "this page", "this article", "this email", "this document", "summari*", "what does it say", "what does this say", "read this", "explain this", "स्क्रीन"],
        "read_screen_text": ["screen", "स्क्रीन"],
        "ui_snapshot": ["click", "press", "button", "type", "fill", "menu", "select", "checkbox", "tick", "untick", "uncheck", "field", "form",
                        "rename", "edit", "dabao", "दबाओ", "क्लिक"],
        "ui_menus": ["menu", "menu bar", "from the", "command"],
        "ui_drag": ["drag", "drop", "move it to", "move the card", "onto"],
        "ui_hover": ["hover", "point at", "mouse over"],
        "ui_press_keys": ["refresh", "reload", "new tab", "close tab", "close this", "close the window", "save this", "go back", "zoom in", "zoom out", "full screen", "fullscreen"],
        "browser_tabs": ["browser", "tab", "tabs", "chrome", "safari", "arc", "this page", "web page", "webpage", "this site", "this website", "summari*"],
        "scroll": ["scroll", "page down", "page up", "स्क्रॉल"],
        "move_character": ["go sit", "sit", "come here", "come out", "go home", "go away", "go play", "go to the left", "go to the right", "left side", "right side", "dance", "sleep", "jump", "wave", "hide", "idhar aao", "nacho", "baith*", "so jao", "इधर आओ", "नाचो", "बैठ"],
        "list_shortcuts": ["shortcut*"],
        "calculate": ["percent*", "plus", "minus", "times", "multipl*", "divided", "calculate", "how much is", "jod*"],
        "remember": ["remember", "call me", "from now on", "my name is", "yaad rakh*", "याद रखो", "याद रखना"],
        "forget": ["forget"],
        "music_control": ["music", "song*", "track", "playback", "pause", "resume", "skip", "next song", "gaana", "gana", "gaane", "गाना", "गाने"],
        "undo_last_action": ["undo", "revert", "take that back", "wapas karo", "वापस"],
        "bring_back": ["reopen", "bring back", "bring it back", "bring that back", "put it back", "put that back", "put back", "by mistake", "accidentally", "by accident", "i closed", "i quit", "i moved", "i deleted", "i trashed", "galti se", "wapas lao", "wapas kholo", "ग़लती से", "गलती से", "वापस"],
        "chirkut_status": ["agent", "agents", "claude", "codex", "status", "progress", "approval*", "waiting for me", "is it done", "done yet", "finished yet", "एजेंट"],
        "chirkut_setting": ["yourself", "your size", "your colo*", "make it bigger", "make it smaller", "get bigger", "get smaller", "be bigger", "be smaller", "text size", "the text", "lyrics", "quiet", "theme", "accent", "colo*r", "setting*", "read aloud", "reading aloud", "aloud", "out loud", "sounds", "tab labels", "meters", "stop listening"],
    ]

    /// Changing something, which is a UI job only when the request names where: "In Suite Desk's settings, turn off
    /// Auto Sync" is, "turn off the lyrics" is Chirkut's own setting (the task suite's rename, note and settings tasks
    /// got no UI tools before, 2026-12-15).
    static let changeVerbs = ["change", "turn off", "turn on", "switch off", "switch on", "toggle", "enable", "disable",
                              "badlo", "badal do", "band karo", "on karo", "off karo", "बदलो", "बदल दो", "बंद करो", "चालू करो"]
    static let place = ["in", "inside", "app", "window", "mein", "में"]

    /// The names of the tools worth sending for this request, best match first. Empty for small
    /// talk and plain questions: the model then answers by itself.
    /// - Parameter earlier: what the request before this one was sent, so "and tomorrow?" still works.
    public static func pick(for prompt: String, from names: [String], earlier: [String] = []) -> [String] {
        let text = " " + prompt.lowercased().replacingOccurrences(of: #"[^\p{L}\p{M}\p{N}.]+"#, with: " ", options: .regularExpression) + " "
        var scores: [String: Int] = [:]
        for name in names {
            // A tool this table does not know is found by the words of its own name.
            let words = hints[name] ?? name.split(separator: "_").filter { $0.count > 3 }.map(String.init)
            scores[name] = words.reduce(0) { $0 + (matches(word: $1, in: text) ? 1 : 0) }
        }
        if names.contains("ui_snapshot"), changeVerbs.contains(where: { matches(word: $0, in: text) }), place.contains(where: { matches(word: $0, in: text) }) {
            scores["ui_snapshot", default: 0] += 1
        }
        var picked = names.filter { scores[$0, default: 0] > 0 }.sorted { scores[$0, default: 0] > scores[$1, default: 0] }
        for name in picked { for group in groups where group.contains(name) { for mate in group where names.contains(mate) && !picked.contains(mate) { picked.append(mate) } } }
        // A short follow-up names nothing itself.
        if picked.isEmpty {
            let count = text.split(separator: " ").count
            if count <= 6 || pointsBack(prompt) && count <= 9 { picked = earlier.filter(names.contains) }
        }
        return Array(picked.prefix(limit))
    }

    /// "Tell me more about that": the request is about what came just before.
    static func pointsBack(_ prompt: String) -> Bool {
        let text = " " + prompt.lowercased() + " "
        return ["more", "it", "that", "this", "again", "else", "same", "those", "them", "explain", "detail*", "aur batao", "phir se"].contains { matches(word: $0, in: text) }
    }

    static func matches(word: String, in text: String) -> Bool {
        guard word.unicodeScalars.allSatisfy({ $0.isASCII }) else { return text.contains(word) }
        if word.hasPrefix(".") { return text.contains(word + " ") }
        let core = NSRegularExpression.escapedPattern(for: word.replacingOccurrences(of: "*", with: "\u{1}")).replacingOccurrences(of: "\u{1}", with: "[a-z]*")
        return text.range(of: "(?<![a-z0-9])\(core)(?![a-z0-9])", options: .regularExpression) != nil
    }
}
