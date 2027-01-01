import AppKit
import Carbon.HIToolbox
import Foundation

// The pure half of the accessibility actions (docs/ASSISTANT-PLAN.md step D): element identity,
// strict re-identification and key combinations. The model follows vercel-labs/agent-desktop
// (Apache-2.0; ideas only, written from scratch in Swift): refs belong to one snapshot, an
// element is found again only by role and stable names (never its value or position on screen),
// and shortcuts that quit, log out or force-quit are refused.

/// What identifies an element across walks. Values and bounds never count: they change while the
/// element stays the same one.
struct UIIdentity: Hashable, Sendable {
    let role: String
    let subrole: String
    let label: String
    let identifier: String
}

/// One interactive element as a snapshot saw it.
struct UIEntry: Sendable, Equatable {
    let identity: UIIdentity
    /// Which of the elements sharing this identity it was, in walk order, and how many there were.
    let occurrence: Int
    let total: Int
    let value: String?
    let enabled: Bool
    /// Where it was, in global top-left points (nil when the app does not say). Never used to find it again.
    var frame: CGRect? = nil

    /// "button", "text field", ... for the model and the approval card.
    var kind: String { UIRoles.name(role: identity.role, subrole: identity.subrole) }
}

enum UIResolution: Equatable {
    case found(Int)
    /// No element with that identity any more.
    case stale
    /// As many lookalikes as before no longer exist, so which one it was is unknown.
    case changed
}

enum UIMatching {
    /// Numbers each identity's occurrences in walk order.
    static func entries(_ identities: [UIIdentity], values: [String?], enabled: [Bool], frames: [CGRect?] = []) -> [UIEntry] {
        var totals: [UIIdentity: Int] = [:]
        for identity in identities { totals[identity, default: 0] += 1 }
        var seen: [UIIdentity: Int] = [:]
        return identities.indices.map { index in
            let identity = identities[index]
            let occurrence = seen[identity, default: 0]
            seen[identity] = occurrence + 1
            return UIEntry(identity: identity, occurrence: occurrence, total: totals[identity] ?? 1,
                           value: values[index], enabled: enabled[index], frame: frames.indices.contains(index) ? frames[index] : nil)
        }
    }

    /// Out of sight: no size, or wholly outside the window (scrolled far away, or in a closed part).
    static func isOffScreen(_ frame: CGRect?, in window: CGRect?) -> Bool {
        guard let frame, let window else { return false }
        return frame.width < 1 || frame.height < 1 || !frame.intersects(window)
    }

    /// Finds the entry again in a fresh walk. Lookalikes resolve by their order only while their
    /// count is unchanged; anything else is refused rather than guessed.
    static func resolve(_ entry: UIEntry, in identities: [UIIdentity]) -> UIResolution {
        let matches = identities.indices.filter { identities[$0] == entry.identity }
        if matches.isEmpty { return .stale }
        guard matches.count == entry.total, entry.occurrence < matches.count else { return .changed }
        return .found(matches[entry.occurrence])
    }
}

/// A ref such as `s7k2:e3`: element 3 of snapshot s7k2.
struct UIRef: Equatable {
    let snapshot: String
    let index: Int

    init(snapshot: String, index: Int) { self.snapshot = snapshot; self.index = index }

    /// Read from anywhere in the text: models copy the whole snapshot line ("stvf:e2 tab “Files”", Gemma 2026-12-16).
    init?(_ text: String) {
        guard let range = text.range(of: #"\bs[a-z0-9]{3}:e[0-9]+\b"#, options: .regularExpression) else {
            // Older and test refs (s7k2:e3) keep the plain form: id, colon, e and a number.
            let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":")
            guard parts.count == 2, parts[1].hasPrefix("e"), let index = Int(parts[1].dropFirst()), index > 0 else { return nil }
            snapshot = String(parts[0]); self.index = index
            return
        }
        let parts = text[range].split(separator: ":")
        guard let index = Int(parts[1].dropFirst()), index > 0 else { return nil }
        snapshot = String(parts[0])
        self.index = index
    }

    var text: String { "\(snapshot):e\(index)" }
}

enum UIRoles {
    /// The roles that get refs. Secure text fields are never among them.
    static let interactive: Set<String> = [
        "AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXComboBox",
        "AXTextField", "AXTextArea", "AXLink", "AXSlider", "AXMenuItem", "AXDisclosureTriangle",
        "AXIncrementor", "AXColorWell", "AXRow", "AXCell", "AXTab",
    ]

    /// Roles whose name usually sits in a child text element.
    static let namedByChildren: Set<String> = ["AXRow", "AXCell", "AXButton", "AXLink", "AXRadioButton"]

    static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox"]

    static func isSecure(role: String, subrole: String) -> Bool {
        role == "AXSecureTextField" || subrole == "AXSecureTextField"
    }

    static func name(role: String, subrole: String) -> String {
        switch (role, subrole) {
        case ("AXCheckBox", "AXSwitch"): "switch"
        case ("AXTextField", "AXSearchField"): "search field"
        // A table's column header sorts the list; Gemma took one labelled "Name" for the New Name field (2026-12-15).
        case ("AXButton", "AXSortButton"): "column header"
        case ("AXButton", "AXCloseButton"): "close button"
        case ("AXButton", "AXMinimizeButton"): "minimize button"
        case ("AXButton", "AXZoomButton"): "zoom button"
        case ("AXButton", "AXFullScreenButton"): "full screen button"
        case ("AXButton", _): "button"
        case ("AXCheckBox", _): "checkbox"
        // AppKit's tab buttons: called tabs, so a model knows a click shows another page of controls.
        case ("AXRadioButton", "AXTabButton"): "tab"
        case ("AXRadioButton", _): "radio button"
        case ("AXPopUpButton", _): "pop-up menu"
        case ("AXMenuButton", _): "menu button"
        case ("AXComboBox", _): "combo box"
        case ("AXTextField", _): "text field"
        case ("AXTextArea", _): "text area"
        case ("AXLink", _): "link"
        case ("AXSlider", _): "slider"
        case ("AXMenuItem", _): "menu item"
        case ("AXDisclosureTriangle", _): "disclosure triangle"
        case ("AXIncrementor", _): "stepper"
        case ("AXColorWell", _): "color well"
        case ("AXRow", _): "row"
        case ("AXCell", _): "cell"
        case ("AXTab", _): "tab"
        default: role.replacingOccurrences(of: "AX", with: "").lowercased()
        }
    }
}

/// A key combination such as `cmd+shift+s`.
struct KeyCombo: Equatable {
    let modifiers: Set<String>   // canonical: cmd, ctrl, alt, shift
    let key: String              // canonical key name

    /// Shortcuts that quit an app, log out, force-quit or lock the Mac. A combination is refused
    /// when its key matches and it holds at least these modifiers: adding a modifier to a
    /// dangerous shortcut usually makes another dangerous one (cmd+shift+q logs out).
    static let blocked: [KeyCombo] = ["cmd+q", "cmd+shift+q", "cmd+alt+esc", "ctrl+cmd+q", "cmd+shift+delete"]
        .compactMap { KeyCombo($0) }

    init?(_ text: String) {
        var modifiers: Set<String> = []
        var key: String?
        for raw in text.lowercased().split(separator: "+").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            switch raw {
            case "cmd", "command", "⌘", "meta": modifiers.insert("cmd")
            case "ctrl", "control", "⌃": modifiers.insert("ctrl")
            case "alt", "option", "opt", "⌥": modifiers.insert("alt")
            case "shift", "⇧": modifiers.insert("shift")
            case "": return nil
            default:
                guard key == nil else { return nil }   // one key per combination
                key = Self.canonical(raw)
            }
        }
        guard let key, Self.keyCodes[key] != nil else { return nil }
        self.modifiers = modifiers
        self.key = key
    }

    var isBlocked: Bool {
        Self.blocked.contains { $0.key == key && $0.modifiers.isSubset(of: modifiers) }
    }

    var keyCode: CGKeyCode { Self.keyCodes[key] ?? 0 }

    var flags: CGEventFlags {
        var flags: CGEventFlags = []
        if modifiers.contains("cmd") { flags.insert(.maskCommand) }
        if modifiers.contains("ctrl") { flags.insert(.maskControl) }
        if modifiers.contains("alt") { flags.insert(.maskAlternate) }
        if modifiers.contains("shift") { flags.insert(.maskShift) }
        return flags
    }

    /// For the approval card: ⌘⇧S.
    var symbol: String {
        let order: [(String, String)] = [("ctrl", "⌃"), ("alt", "⌥"), ("shift", "⇧"), ("cmd", "⌘")]
        let names = ["return": "↩", "tab": "⇥", "space": "Space", "delete": "⌫", "forwarddelete": "⌦", "esc": "Esc",
                     "left": "←", "right": "→", "up": "↑", "down": "↓"]
        return order.filter { modifiers.contains($0.0) }.map(\.1).joined() + (names[key] ?? key.uppercased())
    }

    static func canonical(_ key: String) -> String {
        switch key {
        case "escape", "esc": "esc"
        case "backspace", "delete": "delete"
        case "enter", "return": "return"
        case "arrowleft": "left"
        case "arrowright": "right"
        case "arrowup": "up"
        case "arrowdown": "down"
        default: key
        }
    }

    static let keyCodes: [String: CGKeyCode] = {
        var codes: [String: Int] = [
            "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F,
            "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L,
            "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R,
            "s": kVK_ANSI_S, "t": kVK_ANSI_T, "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X,
            "y": kVK_ANSI_Y, "z": kVK_ANSI_Z,
            "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4,
            "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
            "return": kVK_Return, "tab": kVK_Tab, "space": kVK_Space, "delete": kVK_Delete,
            "forwarddelete": kVK_ForwardDelete, "esc": kVK_Escape,
            "left": kVK_LeftArrow, "right": kVK_RightArrow, "up": kVK_UpArrow, "down": kVK_DownArrow,
            "home": kVK_Home, "end": kVK_End, "pageup": kVK_PageUp, "pagedown": kVK_PageDown,
            ",": kVK_ANSI_Comma, ".": kVK_ANSI_Period, "/": kVK_ANSI_Slash, "-": kVK_ANSI_Minus, "=": kVK_ANSI_Equal,
        ]
        let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12]
        for (index, code) in functionKeys.enumerated() { codes["f\(index + 1)"] = code }
        return codes.mapValues { CGKeyCode($0) }
    }()
}

/// What changed in a window between two walks, in a line or two for the model: it saw "Auto Sync is now off"
/// claimed after only a tab was clicked (Apple Intelligence, 2026-12-15), and a fresh snapshot after every click is
/// a step small models skip.
enum UIDiff {
    struct Seen: Equatable { let kind: String; let label: String; let value: String? }

    /// A value for the model to read, cut with a word about it. Cut at 40 characters in silence, "…call the plumber buy "
    /// read as a line half typed, and Gemma typed "buy bread" into the note again (iMac, 2027-01-01).
    static func shown(_ value: String, limit: Int = 200) -> String {
        value.count <= limit ? value : "\(value.prefix(limit))\u{2026} (cut here, \(value.count) characters in all)"
    }

    static func describe(before: [Seen], after: [Seen], limit: Int = 8) -> String? {
        func key(_ seen: Seen) -> String { seen.kind + "|" + seen.label }
        let old = Dictionary(before.map { (key($0), $0) }, uniquingKeysWith: { first, _ in first })
        let new = Dictionary(after.map { (key($0), $0) }, uniquingKeysWith: { first, _ in first })
        func name(_ seen: Seen) -> String { seen.label.isEmpty ? seen.kind : "\(seen.kind) \u{201C}\(seen.label)\u{201D}" }
        var parts: [String] = []
        let changed = after.filter { seen in old[key(seen)].map { $0.value != seen.value && (seen.value != nil || $0.value == "selected") } ?? false }
        if !changed.isEmpty {
            parts.append("Changed: " + changed.prefix(limit).map { seen in
                let before = old[key(seen)]?.value
                // A row's selection is "selected" or nothing: said in words, not "- → selected".
                if before == nil, seen.value == "selected" { return "\(name(seen)) now selected" }
                if before == "selected", seen.value == nil { return "\(name(seen)) no longer selected" }
                return "\(name(seen)) \(before ?? "-") \u{2192} \(seen.value ?? "-")"
            }.joined(separator: "; ") + ".")
        }
        let appeared = after.filter { old[key($0)] == nil }
        if !appeared.isEmpty {
            parts.append("Now showing: " + appeared.prefix(limit).map { seen in name(seen) + (seen.value.map { " = \(shown($0))" } ?? "") }.joined(separator: ", ")
                         + (appeared.count > limit ? ", and \(appeared.count - limit) more" : "") + ".")
        }
        let gone = before.filter { new[key($0)] == nil }.count
        if gone > 0 { parts.append("\(gone) control\(gone == 1 ? "" : "s") went away.") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}
