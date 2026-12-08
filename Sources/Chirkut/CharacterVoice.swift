import AppKit
import Assistant
import NotchShell

/// Talking with the character: simple orders run at once (`SpokenCommand`), everything else goes
/// to the assistant, and the answer shows beside it.
extension AppDelegate {
    /// True when the words were dealt with here; false leaves them to the Chat tab.
    func runSpoken(_ heard: String) async -> Bool {
        let command = SpokenCommand.parse(heard)
        guard withCharacter else {
            // It is inside the notch, or off: only an order to come out makes sense.
            guard case .character(let order) = command, notch.characterIsOn else { return false }
            if notch.isOpen { notch.toggleOpen() }
            notch.characterObey(order)
            return true
        }
        guard !heard.isEmpty else { notch.characterSay("I did not hear anything.", doing: nil, seconds: 2.5); return true }
        switch command {
        case .character(let order):
            notch.characterSay(order.free ? "Yay!" : ["Okay!", "On it!", "Sure!"].randomElement()!, doing: nil, seconds: 1.6)
            notch.characterObey(order)
        case .scroll(let way, let little):
            do {
                try await ScrollTool.scroll(way, little: little)
                notch.characterHush()
            } catch { tell(error) }
        case .weather(let city):
            notch.characterSay("Checking the weather…", doing: .think, seconds: 20)
            do {
                let report = try await weather.report(city: city)
                speak(report)
                notch.characterSay(report + "\n(Open-Meteo.com)", doing: .talk, seconds: 8)
            } catch { tell(error) }
        case .findFile(let name):
            notch.characterSay("Looking for \(name)…", doing: .think, seconds: 20)
            let files = await filesNamed(name)
            if files.isEmpty { notch.characterSay("I found no file called \(name).", doing: .think, seconds: 5) } else {
                notch.characterSay("Found \(files.count == 1 ? "it" : "these"). Press to show in Finder:", doing: .talk, seconds: 14,
                                   choices: files.map { file in ("\(file.lastPathComponent)  ·  \(file.deletingLastPathComponent().lastPathComponent)", { NSWorkspace.shared.activateFileViewerSelecting([file]) }) })
            }
        case nil: ask(heard)
        }
        return true
    }

    private func ask(_ question: String) {
        guard !chatStore.isResponding else { return notch.characterSay("One moment, I am still on the last one.", doing: .think, seconds: 3) }
        if case .unavailable(let reason) = chatStore.status { return notch.characterSay(reason, doing: .think, seconds: 8) { [weak self] in self?.notch.open(tab: .chat) } }
        let typed = chatStore.draft
        chatStore.draft = question
        notch.characterSay("Hmm…", doing: .think, seconds: 120)
        chatStore.send(byVoice: true)
        chatStore.draft = typed
    }

    /// The step the assistant is at.
    func characterThinks(_ text: String) {
        guard withCharacter, !voice.isListening, let step = text.split(separator: "\n").last, step.hasPrefix("› ") else { return }
        notch.characterSay(String(step.dropFirst(2)), doing: .think, seconds: 120)
    }

    func characterAnswers(_ problem: String?) {
        guard withCharacter, !voice.isListening else { return }
        let answer = problem ?? SpokenReply.speakable(chatStore.messages.last { $0.role == .assistant }?.text ?? "")
        guard !answer.isEmpty else { return notch.characterHush() }
        // An approval card may have sent it into the notch: show the answer there instead.
        guard notch.characterIsOut else { return notch.open(tab: .chat) }
        let short = answer.count > 260 ? answer.prefix(250) + "… (press for more)" : answer[...]
        notch.characterSay(String(short), doing: problem == nil ? .talk : .shock, seconds: min(20, 4 + Double(short.count) / 16)) { [weak self] in self?.notch.open(tab: .chat) }
    }

    private func tell(_ error: Error) {
        notch.characterSay((error as? LocalizedError)?.errorDescription ?? "\(error)", doing: .think, seconds: 9)
    }
}

// MARK: The same for the assistant

@MainActor
final class WeatherTool: AgentTool {
    let spec = ToolSpec(name: "weather", description: "The weather now, today and tomorrow, for the user's city or a named one.",
                        parameters: [ToolParameter("city", .string, "A city; leave out for the user's own", required: false)])
    private let store: WeatherStore
    init(store: WeatherStore) { self.store = store }
    func run(_ arguments: [String: Any]) async throws -> String { try await store.report(city: arguments["city"] as? String) }
}

/// Scrolls what is under the pointer, as the user's own fingers would. Changes nothing, so it does not ask.
@MainActor
final class ScrollTool: AgentTool {
    let spec = ToolSpec(name: "scroll", description: "Scrolls whatever is under the user's pointer.",
                        parameters: [ToolParameter("direction", .string, "up, down, top or bottom"), ToolParameter("little", .boolean, "Only a little", required: false)])

    func run(_ arguments: [String: Any]) async throws -> String {
        let ways: [String: SpokenCommand.Scroll] = ["up": .up, "down": .down, "top": .top, "bottom": .bottom]
        guard let way = ways[(arguments["direction"] as? String ?? "").lowercased()] else { throw ToolFailure("Use up, down, top or bottom.") }
        try await Self.scroll(way, little: arguments["little"] as? Bool ?? false)
        return "Scrolled."
    }

    static func scroll(_ way: SpokenCommand.Scroll, little: Bool) async throws {
        try AccessibilityAccess.require()
        let page = (NSScreen.main?.visibleFrame.height ?? 800) * (little ? 0.25 : 0.7), far = way == .top || way == .bottom
        let steps = far ? 40 : 16, each = (far ? 4000 : page / CGFloat(steps)) * (way == .up || way == .top ? 1 : -1)
        for _ in 0..<steps {
            CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(each), wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
            try await Task.sleep(for: .milliseconds(14))
        }
    }
}

@MainActor
final class CharacterTool: AgentTool {
    let spec = ToolSpec(name: "move_character", description: "Moves you, the character on the user's screen. Give a short order such as: go sit on the left, come here, dance, sleep, go home, come out, go play.",
                        parameters: [ToolParameter("order", .string, "The order, in simple English")])
    private unowned let notch: NotchController
    init(notch: NotchController) { self.notch = notch }

    func run(_ arguments: [String: Any]) async throws -> String {
        guard notch.characterIsOn else { throw ToolFailure("The character is off. The user can turn it on in Settings, Appearance, Let Chirkut out.") }
        guard case .character(let order) = SpokenCommand.parse(arguments["order"] as? String ?? "") else { throw ToolFailure("I do not know that order. Use one like: go sit on the left.") }
        notch.characterObey(order)
        return "Done."
    }
}
