import AppKit
import Assistant
import AVFoundation
import NotchShell
import Observation

/// "Hey Chirkut" without a key. Off until the user turns it on; never while the screen is locked,
/// and paused while the voice key is held.
@MainActor
@Observable
final class HeyChirkut {
    private static let enabledKey = "voice.heyChirkut"
    /// chirkut://talk may start a conversation. Off until the user turns it on: any app can open a link.
    static let siriKey = "voice.siriStarts"

    /// Taught phrases wanted.
    static let lessons = 4

    var isEnabled = UserDefaults.standard.bool(forKey: enabledKey) {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey); refresh() }
    }
    private(set) var problem: String?
    private(set) var needsModel = false
    private(set) var isDownloading = false
    /// What was heard so far while being taught; nil when not.
    private(set) var lesson: [String]?
    /// Teaching just ended with all lessons learned.
    private(set) var justLearned = false
    /// How loud the microphone is and the last words heard. Only while Settings shows them; never saved.
    private(set) var level: Float = 0
    private(set) var lastHeard: (text: String, woke: Bool)?
    @ObservationIgnored var isWatched = false {
        didSet {
            level = 0; lastHeard = nil; justLearned = false
            if isWatched { listener.onLevel = { [weak self] (now: Float) in self?.level = now } } else { listener.onLevel = nil }
        }
    }
    private(set) var learned = UserDefaults.standard.stringArray(forKey: WakeMatcher.learnedKey) ?? []

    /// The order so far (nil once it is complete or given up), then the complete one.
    @ObservationIgnored var onHearing: ((String?) -> Void)?
    @ObservationIgnored var onOrder: ((_ order: String, _ wasCalled: Bool) -> Void)?
    /// The brain can tell who is being spoken to. Without that, a conversation stays open only briefly.
    @ObservationIgnored var canJudge: () -> Bool = { false }
    /// Sentences in a row that were meant for someone else.
    @ObservationIgnored private var overheard = 0
    static let overheardLimit = 3
    /// Its name was heard in the phrase being said, which the recogniser may still rewrite ("Hey Chico").
    @ObservationIgnored private var wasNamed = false
    /// Only its name so far, so the next sentence is for it.
    @ObservationIgnored private var expectsOrder = false
    /// The voice key is listening instead.
    @ObservationIgnored var isDeaf: () -> Bool = { false }
    /// Chirkut is answering (thinking or talking): its name stops it, anything else is its own voice.
    @ObservationIgnored var isAnswering: () -> Bool = { false }
    @ObservationIgnored var onInterrupt: (() -> Void)?
    /// Once called, it stays in the conversation: after every answer it listens again without its
    /// name, until this many seconds of silence, a goodbye, or the screen locks.
    static let silence = 30.0
    private(set) var isTalking = false { didSet { if isTalking != oldValue { onTalking?(isTalking) } } }
    /// A conversation began or ended (music waits meanwhile).
    @ObservationIgnored var onTalking: ((Bool) -> Void)?
    /// Called by a double click or by Siri: the microphone runs for this conversation only.
    @ObservationIgnored private var isCalled = false
    @ObservationIgnored private var lastAnswer = ""
    @ObservationIgnored private var sameAnswers = 0

    /// Starts a conversation without the wake word.
    func talk() {
        guard !isLocked, !isPaused, lesson == nil else { return }
        isCalled = true
        isTalking = true
        repeats = 0
        Self.play("Pop")
        refresh()
        wait()
    }

    /// What Chirkut said last, to tell its own voice from the user.
    @ObservationIgnored private var lastSaid = ""
    @ObservationIgnored var saying: () -> String = { "" }
    /// Sentences taken without its name that were all the same: its own voice going round, as it
    /// once did 21 times (2026-12-08).
    @ObservationIgnored private var repeats = 0
    @ObservationIgnored private var lastOrder = ""
    static let repeatLimit = 3
    /// The start of a sentence that stopped on "the" or "and".
    @ObservationIgnored private var begun = ""
    @ObservationIgnored private var holding: Task<Void, Never>?
    /// False while a song plays that the microphone cannot leave out: its words would be taken for the user's.
    @ObservationIgnored var isQuietAround: () -> Bool = { true }

    /// The voice key is held.
    @ObservationIgnored var isPaused = false { didSet { if isPaused != oldValue { refresh() } } }
    @ObservationIgnored private var isLocked = false
    @ObservationIgnored private let listener = WakeListener()
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var restart: Task<Void, Never>?
    @ObservationIgnored private var hasAnswered = false

    func start() {
        listener.onEvent = { [weak self] event in self?.hear(event) }
        listener.onInterrupted = { [weak self] in self?.log("interrupted"); self?.startAgain() }
        if Self.logFile != nil { listener.onLevel = { [weak self] (now: Float) in self?.log(String(format: "level %.4f clean=", now) + "\(self?.listener.isEchoFree ?? false)") } }
        for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            DistributedNotificationCenter.default().addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isLocked = locked; self?.refresh() }
            }
        }
        // Awake again, or the lid opened and the microphone is back.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.startAgain() }
        }
        NotificationCenter.default.addObserver(forName: AVCaptureDevice.wasConnectedNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    private func refresh() {
        guard (isEnabled || lesson != nil || isCalled), !isPaused, !isLocked else {
            restart?.cancel()
            giveUp()
            listener.stop()
            return
        }
        guard !listener.isRunning else { return }
        Task {
            do {
                try await listener.start()
                problem = nil
                needsModel = false
            } catch {
                if case .needsModel? = error as? VoiceError { needsModel = true }
                problem = (error as? VoiceError) == .noMicrophone ? "Hey Chirkut listens with your Mac's own microphone, and it is not available (is the lid closed?)." : (error as? LocalizedError)?.errorDescription ?? "\(error)"
                lesson = nil
            }
        }
    }

    /// The microphone changed: once things settle, listen again.
    private func startAgain() {
        listener.stop()
        restart?.cancel()
        restart = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { self?.refresh() }
        }
    }

    /// Only from the Download button.
    func download() {
        isDownloading = true
        Task {
            do { try await WakeListener.downloadModel(); problem = nil; needsModel = false } catch { problem = error.localizedDescription }
            isDownloading = false
            refresh()
        }
    }

    // MARK: Teaching

    func teach() { giveUp(); lesson = []; problem = nil; lastHeard = nil; justLearned = false; refresh() }
    func stopTeaching() { lesson = nil; refresh() }

    func forget() {
        learned = []
        justLearned = false
        UserDefaults.standard.removeObject(forKey: WakeMatcher.learnedKey)
    }

    private func learn(_ said: String) {
        guard let phrase = WakeMatcher.teachable(said) else { problem = "That one does not count. Say only \u{201C}Hey Chirkut\u{201D}, then pause."; return }
        problem = nil
        lesson?.append(phrase)
        if !learned.contains(phrase) { learned.append(phrase) }
        UserDefaults.standard.set(learned, forKey: WakeMatcher.learnedKey)
        if lesson?.count == Self.lessons { justLearned = true; Self.play("Glass"); stopTeaching() } else { Self.play("Pop") }
    }

    // MARK: Hearing

    /// Development: CHIRKUT_TALK_LOG=<file> writes what the conversation does, for tests with a computer voice.
    private static let logFile = ProcessInfo.processInfo.environment["CHIRKUT_TALK_LOG"]
    private func log(_ text: @autoclosure () -> String) {
        guard let path = Self.logFile else { return }
        let line = "\(Date().formatted(date: .omitted, time: .standard)) \(text())\n"
        if let file = FileHandle(forWritingAtPath: path) { file.seekToEndOfFile(); file.write(Data(line.utf8)); try? file.close() } else { try? line.write(toFile: path, atomically: true, encoding: .utf8) }
    }

    private func hear(_ event: WakeListener.Event) {
        log("\(event) answering=\(isAnswering()) open=\(waiting != nil) talking=\(isTalking) clean=\(listener.isEchoFree) quiet=\(isQuietAround())")
        guard !isDeaf() else { return }
        if isWatched {
            let text = switch event { case .heard(let text), .pause(let text): text.trimmingCharacters(in: .whitespaces) }
            lastHeard = (text, WakeMatcher(learned: learned).command(in: text) != nil)
        }
        if lesson != nil { if case .pause(let said) = event { learn(said) }; return }
        let matcher = WakeMatcher(learned: learned)
        if isAnswering() {
            let text = switch event { case .heard(let text), .pause(let text): text }
            guard matcher.command(in: text) != nil || isInterruption(text) else { return }
            if matcher.command(in: text) != nil { answer() }
            onInterrupt?()
            keepOpen()
        }
        switch event {
        case .heard(let text):
            if let order = matcher.command(in: text) {
                answer()
                wasNamed = true
                // Now, not after the order: the music must not talk into it.
                isTalking = true
                keepOpen()
                onHearing?(order)
            } else if waiting != nil, !begun.isEmpty || !isNoise(text) {
                holding?.cancel()
                keepOpen()
                // Not the words: they may be someone else's.
                if !canJudge() { onHearing?(VoiceTranscript.join(begun, text)) }
            }
        case .pause(let said):
            let rest = said.split(separator: " ").dropFirst(2).joined(separator: " ")
            let called = matcher.command(in: said) ?? (wasNamed ? rest : nil) ?? WakeMatcher.guesses(in: said).first { if case .character? = SpokenCommand.parse($0) { true } else { false } }
            if called != nil { answer(); repeats = 0; begun = "" }
            hasAnswered = false
            wasNamed = false
            if called == "" { return wait() }
            if called == nil { guard waiting != nil, !isNoise(said) || !begun.isEmpty else { return } }
            take(VoiceTranscript.join(begun, called ?? said), wasCalled: called != nil || expectsOrder)
        }
    }

    /// The user talking over the answer. Only when its own voice cannot be what is heard.
    private func isInterruption(_ text: String) -> Bool {
        guard isTalking, listener.isEchoFree, !WakeMatcher.isEcho(text, of: saying()) else { return false }
        return Self.isStop(text) || text.split(separator: " ").count >= 3
    }

    /// Its own answer through the speakers, or a stray word ("of", "he").
    private func isNoise(_ text: String) -> Bool {
        if WakeMatcher.isEcho(text, of: lastSaid), !(listener.isEchoFree && text.split(separator: " ").count > 3) { return true }
        if isTalking, !listener.isEchoFree, !isQuietAround() { return true }
        return text.split(separator: " ").count < 2 && !Self.isStop(text) && !Self.isGoodbye(text) && !["yes", "no", "yeah", "haan", "nahi", "why", "next", "skip", "हाँ", "नहीं"].contains(text.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)))
    }

    /// A whole sentence: acted on, or held for its end when it stops on "the".
    private func take(_ order: String, wasCalled: Bool) {
        holding?.cancel()
        if begun.isEmpty, WakeMatcher.isUnfinished(order) {
            begun = order
            keepOpen()
            holding = Task { [weak self] in
                try? await Task.sleep(for: .seconds(2.5))
                guard !Task.isCancelled, let self, !self.begun.isEmpty else { return }
                if WakeMatcher.isHalf(self.begun) {
                    // "Open the…": ask for the rest, never guess it.
                    self.onHearing?(self.begun + "…?")
                    try? await Task.sleep(for: .seconds(8))
                    if !Task.isCancelled { self.begun = "" }
                } else { self.act(self.begun, wasCalled: wasCalled) }
            }
            return
        }
        act(order, wasCalled: wasCalled)
    }

    private func act(_ order: String, wasCalled: Bool) {
        expectsOrder = false
        begun = ""
        repeats = !wasCalled && WakeMatcher.isEcho(order, of: lastOrder) ? repeats + 1 : 0
        lastOrder = order
        guard repeats < Self.repeatLimit else { return end() }
        waiting?.cancel()
        waiting = nil
        if Self.isGoodbye(order) { onInterrupt?(); return end() }
        isTalking = true
        onOrder?(order, wasCalled)
    }

    static func isStop(_ text: String) -> Bool {
        text.range(of: #"^\s*(please )?(stop|stop it|stop talking|don'?t talk|do not talk|keep quiet|silence|quiet|be quiet|shut up|enough|cancel|never ?mind|wait|chup|bas|ruk|ruko|रुको|बस|चुप)( please)?[.!]?\s*$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func isGoodbye(_ text: String) -> Bool {
        text.range(of: #"^\s*(ok(ay)?,? )?(thanks?,? |thank you,? )?(bye|goodbye|bye bye|that'?s all|that is all|that will be all|stop listening|go to sleep now|talk to you later|alvida|bas itna hi|अलविदा)( chirkut| for now| thanks| thank you)*[.!]?\s*$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// The last sentence was for someone else. After a few of those the user is busy with people.
    func ignored() {
        log("ignored")
        overheard += 1
        guard overheard < Self.overheardLimit else { return end() }
        keepOpen()
    }

    /// Chirkut has answered: listen for what comes next.
    func answered(_ said: String = "") {
        lastSaid = said
        overheard = 0
        log("answered")
        guard listener.isRunning, lesson == nil, isTalking else { return }
        // The same answer again and again means it is answering a song or a television.
        sameAnswers = !said.isEmpty && said == lastAnswer ? sameAnswers + 1 : 0
        lastAnswer = said
        guard sameAnswers < 2 else { return end() }
        if !listener.isEchoFree {
            // Its own last words are still in the air and in the recogniser.
            waiting?.cancel()
            waiting = Task { [weak self] in
                try? await Task.sleep(for: .seconds(0.3))
                guard !Task.isCancelled, let self else { return }
                await self.listener.forget()
                guard !Task.isCancelled else { return }
                self.keepOpen()
            }
        } else { keepOpen() }
    }

    /// Listens without its name for a while longer.
    private func keepOpen(_ wanted: Double = silence) {
        let seconds = canJudge() ? wanted : min(wanted, 8)
        waiting?.cancel()
        waiting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { self?.end() }
        }
    }

    /// The conversation is over; the next one starts with its name.
    private func end() {
        let was = isTalking
        log("end")
        waiting?.cancel()
        waiting = nil
        holding?.cancel()
        begun = ""
        repeats = 0
        isTalking = false
        expectsOrder = false
        wasNamed = false
        sameAnswers = 0
        overheard = 0
        let called = isCalled
        isCalled = false
        if called, !isEnabled { refresh() }
        if was { Self.play("Tink") }
        onEnd?()
    }
    @ObservationIgnored var onEnd: (() -> Void)?

    /// One soft sound per call, so it is clear it heard its name even when the character is away.
    private func answer() {
        guard !hasAnswered else { return }
        hasAnswered = true
        Self.play("Pop")
    }

    private static func play(_ name: String) { NSSound(named: NSSound.Name(name))?.play() }

    /// Only its name so far: "Yes?", and the next thing said is the order.
    private func wait() {
        expectsOrder = true
        onHearing?("")
        // Called by mistake, or thought better of: not half a minute of silence.
        keepOpen(10)
    }

    private func giveUp() {
        guard waiting != nil || isTalking else { return }
        onHearing?(nil)
        end()
    }
}
