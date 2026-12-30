import Foundation

/// A key with its modifiers, in Carbon's terms (virtual key code, `cmdKey | optionKey ...`), so the
/// app can hand it straight to `RegisterEventHotKey`. `label` is what the key printed when it was
/// recorded, so it matches the keyboard layout in use (a recorded "Z" on a German layout says Z).
public struct HotKeyCombo: Codable, Hashable, Sendable {
    public let keyCode: UInt32
    public let modifiers: UInt32
    public let label: String

    public init(keyCode: UInt32, modifiers: UInt32, label: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.label = label
    }

    // Carbon's modifier masks (Events.h), spelled out so this file needs no Carbon import.
    public static let command: UInt32 = 1 << 8, shift: UInt32 = 1 << 9, option: UInt32 = 1 << 11, control: UInt32 = 1 << 12
    static let all = command | shift | option | control

    /// "⌃⌥Space", in Apple's order: Control, Option, Shift, Command.
    public var display: String {
        var text = ""
        if modifiers & Self.control != 0 { text += "⌃" }
        if modifiers & Self.option != 0 { text += "⌥" }
        if modifiers & Self.shift != 0 { text += "⇧" }
        if modifiers & Self.command != 0 { text += "⌘" }
        return text + label
    }

    /// Two combos are the same shortcut when key and modifiers match; the label is only how it reads.
    public func sameKeys(as other: HotKeyCombo) -> Bool { keyCode == other.keyCode && modifiers == other.modifiers }
}

/// The actions a system-wide shortcut can run. Raw values are what is stored; never rename one.
public enum ShortcutAction: String, CaseIterable, Codable, Sendable {
    case toggleNotch, showWaiting, goToTerminal, typeInChat, askSelection, talkWhileHeld, stopTalking, pressMain, mute, quietHour, clipboard, bringBack

    public var label: String {
        switch self {
        case .toggleNotch: "Open or close the notch"
        case .showWaiting: "Show the waiting card"
        case .goToTerminal: "Go to the agent's terminal"
        case .typeInChat: "Type in Chat"
        case .askSelection: "Ask about the selected text"
        case .talkWhileHeld: "Talk, while held"
        case .stopTalking: "Stop talking"
        case .pressMain: "Press the main button"
        case .mute: "Mute"
        case .quietHour: "Quiet for an hour"
        case .clipboard: "Search what you copied"
        case .bringBack: "Undo a closed app or moved file"
        }
    }

    /// Virtual key codes (kVK_ANSI_*), with ⌃⌥: a pair apps rarely claim.
    public var standard: HotKeyCombo {
        let both = HotKeyCombo.control | HotKeyCombo.option
        return switch self {
        case .toggleNotch: HotKeyCombo(keyCode: 49, modifiers: both, label: "Space")
        case .showWaiting: HotKeyCombo(keyCode: 0, modifiers: both, label: "A")
        case .goToTerminal: HotKeyCombo(keyCode: 17, modifiers: both, label: "T")
        case .typeInChat: HotKeyCombo(keyCode: 8, modifiers: both, label: "C")
        case .askSelection: HotKeyCombo(keyCode: 44, modifiers: both, label: "/")
        case .talkWhileHeld: HotKeyCombo(keyCode: 9, modifiers: both, label: "V")
        case .stopTalking: HotKeyCombo(keyCode: 1, modifiers: both, label: "S")
        case .pressMain: HotKeyCombo(keyCode: 36, modifiers: both, label: "Return")
        case .mute: HotKeyCombo(keyCode: 46, modifiers: both, label: "M")
        case .quietHour: HotKeyCombo(keyCode: 12, modifiers: both, label: "Q")
        case .clipboard: HotKeyCombo(keyCode: 4, modifiers: both, label: "H")
        case .bringBack: HotKeyCombo(keyCode: 6, modifiers: both, label: "Z")
        }
    }
}

/// Which combo runs which action: the standard ones unless the person changed them. A changed
/// shortcut is stored; one turned off is stored as off; the rest follow the standard set, so a
/// later version's new default still reaches people who never touched it.
public struct ShortcutMap: Equatable, Sendable {
    public static let key = "shortcuts.custom"
    /// ⌃⌥1 to ⌃⌥4 pick an answer. A fixed group, kept out of the editable list, but no edited
    /// shortcut may take one of them.
    public static let answerKeys: [HotKeyCombo] = [18, 19, 20, 21].enumerated().map {
        HotKeyCombo(keyCode: $0.element, modifiers: HotKeyCombo.control | HotKeyCombo.option, label: "\($0.offset + 1)")
    }

    /// nil means turned off.
    private var changed: [ShortcutAction: HotKeyCombo?] = [:]

    public init() {}

    public func combo(for action: ShortcutAction) -> HotKeyCombo? {
        if let entry = changed[action] { return entry }
        return action.standard
    }

    public func isStandard(_ action: ShortcutAction) -> Bool { changed[action] == nil }
    public var isAllStandard: Bool { changed.isEmpty }

    public enum Refusal: Error, Equatable, Sendable {
        /// Needs Control, Option or Command: Shift alone, or no modifier, would take over typing.
        case needsModifier
        /// Another Chirkut action already uses it.
        case taken(by: ShortcutAction)
        /// One of ⌃⌥1 to ⌃⌥4, which pick an answer.
        case answerKey
    }

    /// Why a combo cannot run `action`, or nil if it can.
    public func refusal(_ combo: HotKeyCombo, for action: ShortcutAction) -> Refusal? {
        let mods = combo.modifiers & HotKeyCombo.all
        guard mods & (HotKeyCombo.control | HotKeyCombo.option | HotKeyCombo.command) != 0 else { return .needsModifier }
        if Self.answerKeys.contains(where: { $0.sameKeys(as: combo) }) { return .answerKey }
        if let owner = ShortcutAction.allCases.first(where: { $0 != action && self.combo(for: $0)?.sameKeys(as: combo) == true }) {
            return .taken(by: owner)
        }
        return nil
    }

    /// Sets a new combo, unless refused. Setting the standard combo back clears the change.
    public mutating func set(_ combo: HotKeyCombo, for action: ShortcutAction) throws(Refusal) {
        if let refusal = refusal(combo, for: action) { throw refusal }
        changed[action] = combo.sameKeys(as: action.standard) ? nil : .some(combo)
    }

    public mutating func turnOff(_ action: ShortcutAction) { changed[action] = .some(nil) }
    public mutating func reset(_ action: ShortcutAction) {
        changed[action] = nil
        // Back to standard may collide with a shortcut moved onto it since; that one goes off.
        let standard = action.standard
        for other in ShortcutAction.allCases where other != action {
            if let entry = changed[other], let combo = entry, combo.sameKeys(as: standard) { changed[other] = .some(nil) }
        }
    }
    public mutating func resetAll() { changed = [:] }

    /// Every action with a combo, for registering.
    public var active: [(ShortcutAction, HotKeyCombo)] {
        ShortcutAction.allCases.compactMap { action in combo(for: action).map { (action, $0) } }
    }

    // MARK: Storage

    private struct Stored: Codable { var action: String; var combo: HotKeyCombo? }

    public static func load(_ defaults: UserDefaults = .standard) -> ShortcutMap {
        var map = ShortcutMap()
        guard let data = defaults.data(forKey: key),
              let entries = try? JSONDecoder().decode([Stored].self, from: data) else { return map }
        for entry in entries {
            // Unknown actions (from a newer version) are skipped; a stored combo that now collides
            // with something is dropped rather than registered twice.
            guard let action = ShortcutAction(rawValue: entry.action) else { continue }
            if let combo = entry.combo { try? map.set(combo, for: action) } else { map.turnOff(action) }
        }
        return map
    }

    public func save(_ defaults: UserDefaults = .standard) {
        let entries = ShortcutAction.allCases.compactMap { action in
            changed[action].map { Stored(action: action.rawValue, combo: $0) }
        }
        if entries.isEmpty { defaults.removeObject(forKey: Self.key); return }
        defaults.set(try? JSONEncoder().encode(entries), forKey: Self.key)
    }
}
