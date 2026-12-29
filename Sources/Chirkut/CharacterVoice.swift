import AppKit
import Assistant
import NotchShell

/// Talking with the character: simple orders run at once (`SpokenCommand`), everything else goes
/// to the assistant, and the answer shows beside it.
extension AppDelegate {
    /// True when the words were dealt with here; false leaves them to the Chat tab.
    func runSpoken(_ heard: String) async -> Bool {
        // The person's own phrases come first, character out or not.
        if let phrase = QuickPhrases.match(heard, in: QuickPhrases.load()) {
            await run(phrase)
            return true
        }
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
            // A film together gets its own line (the owner's ask, 2026-12-11).
            let line = order.act == .movie ? "Popcorn ready. Let's watch!" : order.free ? "Yay!" : Personality.current.obeys.randomElement()!
            notch.characterSay(line, doing: nil, seconds: order.act == .movie ? 2.4 : 1.6)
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
        case .open(let name):
            do { if try await open(name) { notch.characterSay("Opening \(name).", doing: nil, seconds: 2) } else { ask(heard) } } catch { tell(error) }
        case .search(let words, let site):
            let pages = ["google": "https://www.google.com/search?q=", "youtube": "https://www.youtube.com/results?search_query=", "amazon": "https://www.amazon.in/s?k=", "wikipedia": "https://en.wikipedia.org/w/index.php?search="]
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: "-._~")
            if let page = pages[site], let query = words.addingPercentEncoding(withAllowedCharacters: allowed), let url = URL(string: page + query) { NSWorkspace.shared.open(url) }
            notch.characterSay("Searching \(site.capitalized) for \(words).", doing: nil, seconds: 2.5)
        case .click(let words): await click(words)
        case .email:
            notch.characterSay("Checking your email…", doing: .think, seconds: 40)
            do {
                let mail = try await UnreadMail.check(browser: browserCall)
                // Only the number aloud: others may be in the room.
                speak("You have \(mail.count) unread.")
                notch.characterSay(mail.words, doing: .talk, seconds: 14)
            } catch { tell(error) }
        case .music(let order):
            let result = controlMusic(order)
            // Not aloud: it would talk over the song, or into the quiet it just made.
            notch.characterSay(result, doing: nil, seconds: 2.5)
        case .status:
            let status = ownStatus()
            speak(status.split(separator: "\n").prefix(3).joined(separator: " "))
            notch.characterSay(status, doing: .talk, seconds: 14)
        case nil: ask(heard)
        }
        return true
    }

    /// The browser extension, when it is connected.
    private var browserCall: BrowserCall? {
        guard browserLink.connectedBrowser != nil else { return nil }
        return { [browserLink] method, params in try await browserLink.request(method, params: params) }
    }

    func open(_ name: String) async throws -> Bool {
        let sites = ["youtube": "youtube.com", "gmail": "mail.google.com", "google": "google.com", "github": "github.com", "linkedin": "linkedin.com", "instagram": "instagram.com", "twitter": "x.com", "reddit": "reddit.com", "chatgpt": "chatgpt.com", "claude": "claude.ai", "amazon": "amazon.in", "netflix": "netflix.com", "google maps": "maps.google.com", "google drive": "drive.google.com", "google calendar": "calendar.google.com", "whatsapp web": "web.whatsapp.com"]
        let apps = ["settings": "System Settings", "chrome": "Google Chrome", "brave": "Brave Browser", "vs code": "Visual Studio Code"]
        // An installed app first, so "open Claude" opens the app.
        if !name.contains("."), try await openApp(named: apps[name] ?? name) { return true }
        guard let host = name.contains(".") ? name : sites[name], let url = URL(string: "https://" + host) else { return false }
        return NSWorkspace.shared.open(url)
    }

    private func click(_ words: String) async {
        notch.characterSay("Looking for \u{201C}\(words)\u{201D}…", doing: .think, seconds: 20)
        do {
            let found = try await SpokenClick.find(words, browser: browserCall)
            guard let first = found.first else { return notch.characterSay("I do not see \u{201C}\(words)\u{201D} in this window.", doing: .think, seconds: 5) }
            if found.count == 1, !first.needsAsking {
                try await first.press()
                return notch.characterSay("Clicked \(first.label).", doing: nil, seconds: 2)
            }
            notch.characterSay(found.count == 1 ? "Press this in \(first.place)?" : "Which one in \(first.place)?", doing: .listen, seconds: 15,
                               choices: found.map { target in (target.label, { [weak self] in self?.press(target) }) } + [("No", {})])
        } catch { tell(error) }
    }

    private func press(_ target: SpokenClick) {
        Task { @MainActor [weak self] in
            do { try await target.press() } catch { self?.tell(error) }
        }
    }

    /// Hands-free: the same as holding the key, started by "Hey Chirkut".
    func startHeyChirkut() {
        heyChirkut.isDeaf = { [weak self] in self?.voice.isListening ?? true }
        heyChirkut.isAnswering = { [weak self] in self.map { $0.notch.characterIsSpeaking() || $0.chatStore.isResponding } ?? false }
        heyChirkut.onInterrupt = { [weak self] in self?.hushAnswer() }
        heyChirkut.onHearing = { [weak self] order in
            if order == "" { self?.warmVoice() }
            guard let self, self.notch.characterIsOut else { return }
            if let order { self.notch.characterSay(order.isEmpty ? Personality.current.greets : Hinglish.shown(order), doing: .listen, seconds: 12) } else { self.notch.characterHush() }
        }
        // Said over the answer while it held its voice: the brain decides who it was for.
        heyChirkut.onBargeIn = { [weak self] said in
            guard let self else { return }
            Task {
                if let judge = self.chatStore.provider as? JudgingProvider, let decision = await judge.judge(said, wasCalled: false), !decision.isForMe { return self.heyChirkut.goOn() }
                self.heyChirkut.takeOver()
            }
        }
        heyChirkut.onBusyMicrophone = { [weak self] apps in
            let names = apps.map { id in NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? id }
            self?.notch.flash("\(names.joined(separator: ", ")) is using the microphone, so I am not listening", for: .seconds(5))
        }
        heyChirkut.onCannotListen = { [weak self] why in
            guard why == .microphoneDenied else { self?.notch.flash(why.errorDescription ?? "I cannot hear you", for: .seconds(6)); return }
            self?.notch.showBanner(IslandBanner(
                id: Self.microphoneBanner, symbol: "mic.slash.fill", title: "The microphone is off for Chirkut",
                subtitle: "Turn on Chirkut under Microphone, then try again.", tint: .failed,
                actions: [.init(id: Self.openMicrophoneAction, label: "Open Settings", isPrimary: true)],
                until: Date().addingTimeInterval(20)
            ), asked: true)
        }
        heyChirkut.onSilentMicrophone = { [weak self] in self?.notch.flash("I cannot hear you: the microphone is silent (muted, or the lid is closed)", for: .seconds(6)) }
        heyChirkut.canJudge = { [weak self] in (self?.chatStore.provider as? JudgingProvider)?.canJudge ?? false }
        heyChirkut.onOrder = { [weak self] order, wasCalled in
            guard let self else { return }
            self.withCharacter = self.notch.characterIsOut
            // "Hey Chirkut, stop": only that.
            if HeyChirkut.isStop(order) {
                self.hushAnswer()
                self.heyChirkut.answered()
                return self.notch.characterHush()
            }
            Task {
                // People talk to each other too: the brain decides whether this was for Chirkut.
                // A voice-started job waiting on a card (slice 8.1): a clear yes allows that card, anything else is a no.
                // Before the "is this for me" judge, which could take a bare "yes" for side talk and let the card time out.
                if self.spokenJob != nil, let card = self.assistantApprovals.newest {
                    let yes = SpokenJob.approves(order)
                    self.heyChirkut.log("approval by voice: \(yes ? "yes" : "no") (\"\(order)\") for \(card.detail)")
                    self.assistantApprovals.resolve(card.id, allow: yes)
                    self.sayToUser(yes ? "Okay, doing it." : "Okay, not doing it.")
                    self.heyChirkut.answered()
                    return
                }
                if !wasCalled, let judge = self.chatStore.provider as? JudgingProvider, let decision = await judge.judge(order, wasCalled: false), !decision.isForMe { return self.heyChirkut.ignored() }
                // While a job runs, what is said to Chirkut changes it (slice 8.1): it goes in the job's log and with
                // every later step. "Stop" was handled above; a new job waits until this one ends.
                if self.chatStore.isResponding, let agent = self.chatStore.provider as? AgentChatProvider, agent.activeJob != nil {
                    if SpokenJob.typed(order) != nil {
                        self.sayToUser("A job is already running. Say stop first, then start the new one.")
                    } else if let change = SpokenJob.amendment(order), agent.amend(change) {
                        self.heyChirkut.log("job changed by voice: \(change)")
                        self.sayToUser(SpokenJob.amended(change))
                    }
                    self.heyChirkut.answered()
                    return
                }
                // "Start a job to …" (slice 8.1): before the quick phrases and commands, so a job that mentions
                // scrolling is not taken for a scroll. The goal is read back in one sentence, then the job starts.
                if let typed = SpokenJob.typed(order), let goal = GoalContract.parse(typed) {
                    self.heyChirkut.log("job by voice: \(goal.headline)")
                    self.startSpokenJob(typed, readBack: SpokenJob.readBack(goal))
                    return
                }
                if await self.runSpoken(order) {
                    // Logged, or the talk log reads "no action" for a scroll or click the character did (2026-12-15).
                    self.heyChirkut.log("done without the assistant: \(SpokenCommand.parse(order).map { "\($0)" } ?? "a quick phrase") for \"\(order)\"")
                    // Done without the assistant: listen for the next thing. (Its answers say so themselves.)
                    if !self.chatStore.isResponding, !self.notch.characterIsSpeaking() { self.heyChirkut.answered() }
                    return
                }
                self.notch.open(tab: .chat)
                self.chatStore.draft = VoiceTranscript.join(self.chatStore.draft, order)
                self.chatStore.send(byVoice: true)
            }
        }
        // A song would be heard as the user, so it waits, as it does for Siri.
        heyChirkut.onTalking = { [weak self] talking in self?.holdMusic(talking) }
        notch.onCharacterCall = { [weak self] in self?.heyChirkut.talk() }
        heyChirkut.start()
        talkKey.onTap = { [weak self] in self?.heyChirkut.toggleTalk() }
        talkKey.refresh()
    }

    /// A short line about a running job: shown by the character, said when spoken replies are on.
    func sayToUser(_ line: String) {
        notch.characterSay(line, doing: .listen, seconds: 5)
        if voiceSettings.spokenReplies, attention.soundsEnabled, !quiet.isQuiet, !voice.isListening { sayAloud(line) }
    }

    /// A job said aloud: its goal read back (shown, and said when spoken replies are on), then started as if typed.
    func startSpokenJob(_ typed: String, readBack: String) {
        hushAnswer()
        notch.characterSay(readBack, doing: .think, seconds: 6)
        if voiceSettings.spokenReplies, attention.soundsEnabled, !quiet.isQuiet, !voice.isListening { sayAloud(readBack) }
        notch.open(tab: .chat)
        chatStore.draft = typed
        chatStore.send(byVoice: true)
        // The read-back counts as the first thing said: the next line comes 20 seconds later at the earliest.
        spokenJob = JobProgressVoice(started: Date())
    }

    func ask(_ question: String) {
        // A new question replaces the one still being answered.
        hushAnswer()
        if case .unavailable(let reason) = chatStore.status { return notch.characterSay(reason, doing: .think, seconds: 8) { [weak self] in self?.notch.open(tab: .chat) } }
        let typed = chatStore.draft
        chatStore.draft = question
        notch.characterSay(Personality.current.thinks, doing: .think, seconds: 120)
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
        let answer = problem ?? Hinglish.shown(SpokenReply.speakable(chatStore.messages.last { $0.role == .assistant }?.text ?? ""))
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
    let spec = ToolSpec(name: "move_character", description: "Moves you, the character on the user's screen. Give a short order such as: go sit on the left, come here, dance, sleep, go home, come out, go play, watch a movie (popcorn), coffee, headphones, sunglasses, crown, pillow.",
                        parameters: [ToolParameter("order", .string, "The order, in simple English")])
    private unowned let notch: NotchController
    init(notch: NotchController) { self.notch = notch }

    func run(_ arguments: [String: Any]) async throws -> String {
        guard notch.characterIsOn else { throw ToolFailure("The character is off. The user can turn it on in Settings, Chirkut, Let Chirkut out of the notch.") }
        guard case .character(let order) = SpokenCommand.parse(arguments["order"] as? String ?? "") else { throw ToolFailure("I do not know that order. Use one like: go sit on the left.") }
        notch.characterObey(order)
        return "Done."
    }
}
