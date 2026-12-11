import Foundation

/// The person's own voice commands: "Hey Chirkut, focus" runs the steps they chose, in order.
/// Checked before the built-in orders, so a phrase can reuse any words.
public struct QuickPhrase: Codable, Equatable, Identifiable, Sendable {
    /// One thing a phrase does. Raw values are stored; never rename one.
    public enum Step: Codable, Equatable, Sendable {
        /// An app by name, a link, or a file or folder path.
        case open(String)
        /// A shortcut from the Shortcuts app, by its name.
        case shortcut(String)
        /// Quiet for an hour (only turns it on; saying it twice does not end it).
        case quietHour
        case pauseMusic
        case playMusic
        /// Asks Chirkut, as if these words were said to it.
        case ask(String)

        public enum Kind: String, CaseIterable, Sendable {
            case open, shortcut, quietHour, pauseMusic, playMusic, ask
            public var label: String {
                switch self {
                case .open: "Open an app, link or file"
                case .shortcut: "Run a shortcut"
                case .quietHour: "Quiet for an hour"
                case .pauseMusic: "Pause music"
                case .playMusic: "Play music"
                case .ask: "Ask Chirkut"
                }
            }
            /// What the text field asks for; nil when the step takes no text.
            public var placeholder: String? {
                switch self {
                case .open: "Notes, https://…, or ~/Documents/standup.md"
                case .shortcut: "The shortcut's name in the Shortcuts app"
                case .ask: "What's on my calendar today?"
                case .quietHour, .pauseMusic, .playMusic: nil
                }
            }
            public func step(_ text: String) -> Step {
                switch self {
                case .open: .open(text)
                case .shortcut: .shortcut(text)
                case .quietHour: .quietHour
                case .pauseMusic: .pauseMusic
                case .playMusic: .playMusic
                case .ask: .ask(text)
                }
            }
        }

        public var kind: Kind {
            switch self {
            case .open: .open
            case .shortcut: .shortcut
            case .quietHour: .quietHour
            case .pauseMusic: .pauseMusic
            case .playMusic: .playMusic
            case .ask: .ask
            }
        }

        public var text: String {
            switch self {
            case .open(let text), .shortcut(let text), .ask(let text): text
            case .quietHour, .pauseMusic, .playMusic: ""
            }
        }

        /// "Opens Notes", for the list in Settings.
        public var summary: String {
            switch self {
            case .open(let text): "opens \(text)"
            case .shortcut(let name): "runs the shortcut \u{201C}\(name)\u{201D}"
            case .quietHour: "quiet for an hour"
            case .pauseMusic: "pauses music"
            case .playMusic: "plays music"
            case .ask(let text): "asks \u{201C}\(text)\u{201D}"
            }
        }

        /// A step with its text missing does nothing; Settings keeps it from being saved.
        public var isComplete: Bool { kind.placeholder == nil || !text.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    public var id: UUID
    /// What the person says after "Hey Chirkut".
    public var words: String
    public var steps: [Step]

    public init(id: UUID = UUID(), words: String, steps: [Step]) {
        self.id = id
        self.words = words
        self.steps = steps
    }

    /// "Quiet for an hour and pauses music".
    public var summary: String {
        let parts = steps.map(\.summary)
        guard let first = parts.first else { return "Does nothing yet" }
        let text = parts.count == 1 ? first : parts.dropLast().joined(separator: ", ") + " and " + parts.last!
        return first.prefix(1).uppercased() + text.dropFirst()
    }
}

public enum QuickPhrases {
    public static let key = "quickPhrases"
    /// Set once the example was offered, so deleting it keeps it deleted.
    static let seededKey = "quickPhrases.seeded"

    /// The example from the Settings design: works on any Mac with nothing to fill in.
    public static let example = QuickPhrase(words: "focus", steps: [.quietHour, .pauseMusic])

    public static func load(_ defaults: UserDefaults = .standard) -> [QuickPhrase] {
        if !defaults.bool(forKey: seededKey) {
            defaults.set(true, forKey: seededKey)
            if defaults.data(forKey: key) == nil { save([example], defaults) }
        }
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([QuickPhrase].self, from: data)) ?? []
    }

    public static func save(_ phrases: [QuickPhrase], _ defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(phrases), forKey: key)
    }

    /// The phrase these words say, if any. Speech writes "stand up" for "standup" and adds
    /// "Hey Chirkut", "please" and full stops, so all of that is set aside before comparing.
    public static func match(_ heard: String, in phrases: [QuickPhrase]) -> QuickPhrase? {
        let said = squeezed(heard)
        guard !said.isEmpty else { return nil }
        return phrases.first { !$0.steps.isEmpty && squeezed($0.words) == said }
    }

    public static func squeezed(_ text: String) -> String {
        var text = text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        text = text.replacingOccurrences(of: #"[.,!?;:\x{0964}"'\-]+"#, with: " ", options: .regularExpression)
        // "Hey Chirkut", however the speech model spells it.
        text = text.replacingOccurrences(of: #"^\s*((hey|hi|ok|okay|hello|arre)\s+)?((ch|sh)[a-z]*\s?(kut|cut|coot|kud|kat|cat|cook|kit))\b"#, with: "", options: .regularExpression)
        text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        text = text.replacingOccurrences(of: #"^((please|can you|could you|just) )+|( please| now)+$"#, with: "", options: .regularExpression)
        return text.filter { !$0.isWhitespace }
    }
}
