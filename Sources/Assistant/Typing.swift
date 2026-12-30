import AppKit
import Carbon.HIToolbox
import Foundation

/// Typing for fields that refuse a value set through Accessibility (web views, custom fields): Unicode key
/// events for short text, the clipboard for long text. Never while Secure Input is on.
@MainActor
public enum Typing {
    /// One key event carries at most this many UTF-16 units (the system's limit is 20).
    nonisolated static let chunk = 20
    /// Longer than this, text is pasted: hundreds of key events are slow, and an app may drop some.
    nonisolated static let pasteAbove = 200

    /// The text in pieces of at most `chunk` UTF-16 units, never splitting a character (an emoji with its skin
    /// tone, a Devanagari cluster): a split one arrives as two broken halves.
    nonisolated static func chunks(_ text: String, max: Int = chunk) -> [String] {
        var out: [String] = [], current = ""
        for character in text {
            if !current.isEmpty, current.utf16.count + character.utf16.count > max { out.append(current); current = "" }
            current.append(character)
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    /// macOS turns Secure Input on while a password field has focus: typing then could land in it.
    public static var secureInputOn: Bool { IsSecureEventInputEnabled() }

    /// Types `text` into the app (its focused field) with tagged key events, or pastes it when long.
    static func type(_ text: String, into pid: pid_t, poster: InputPoster) async throws -> String {
        guard !secureInputOn else { throw ToolFailure("A password field has the keyboard (Secure Input is on), so Chirkut does not type.") }
        if text.count > pasteAbove {
            try await paste(text, into: pid, poster: poster)
            return "pasted"
        }
        try poster.post(.text(text), to: .process(pid))
        return "typed as keys"
    }

    /// Puts the text on the clipboard, presses ⌘V in the app, and puts the person's clipboard back.
    static func paste(_ text: String, into pid: pid_t, poster: InputPoster) async throws {
        let saved = (NSPasteboard.general.pasteboardItems ?? []).map { item in
            Dictionary(uniqueKeysWithValues: item.types.compactMap { type in item.data(forType: type).map { (type, $0) } })
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        // Here for less than a second: clipboard histories, Chirkut's own included, should not keep it.
        NSPasteboard.general.setData(Data(), forType: ClipReader.transient)
        let ours = NSPasteboard.general.changeCount
        defer {
            // Only if nothing else was copied meanwhile.
            if NSPasteboard.general.changeCount == ours {
                NSPasteboard.general.clearContents()
                let items = saved.map { entry -> NSPasteboardItem in
                    let item = NSPasteboardItem()
                    for (type, data) in entry { item.setData(data, forType: type) }
                    return item
                }
                // It is not a new copy either.
                items.first?.setData(Data(), forType: ClipReader.transient)
                if !items.isEmpty { NSPasteboard.general.writeObjects(items) }
            }
        }
        try poster.post(.key(CGKeyCode(kVK_ANSI_V), flags: .maskCommand), to: .process(pid))
        try await Task.sleep(for: .milliseconds(400))
    }
}

extension Typing {
    /// Presses ⌘V in an app, for something the user picked to paste. False when a password field has the keyboard
    /// or Chirkut may not press keys. Not through the arbiter: that stops the agent when the user touches the Mac, and
    /// this is the user.
    public static func pressPaste(in pid: pid_t) -> Bool {
        guard !secureInputOn, AXIsProcessTrusted() else { return false }
        return (try? TaggedEventPoster().post(.key(CGKeyCode(kVK_ANSI_V), flags: .maskCommand), to: .process(pid))) != nil
    }
}

/// Development: ui_type through the real tools into a field that refuses Accessibility values (Suite Desk's Raw
/// tab), so the keystroke and paste fallbacks run (Sources/Chirkut, CHIRKUT_TYPE_CHECK).
public enum TypingCheck {
    @MainActor
    public static func run(app name: String, texts: [String]) async -> [String] {
        let store = UISnapshotStore(), log = AssistantUndoLog()
        var out: [String] = []
        for text in texts {
            do {
                _ = try await UISnapshotTool(store: store).run(["app": name])
                guard let snapshot = store.current, let index = snapshot.entries.firstIndex(where: { $0.identity.label == "Raw text" }) else {
                    return out + ["The Raw text field was not in the snapshot."]
                }
                out.append(try await UITypeTool(store: store, log: log).run(["ref": "\(snapshot.id):e\(index + 1)", "text": text]))
            } catch { out.append("failed: \(error)") }
            try? await Task.sleep(for: .milliseconds(300))
        }
        return out
    }
}
