import AppKit
import Assistant
import AVFoundation
import NotchShell
import Observation
import os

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

    var isEnabled = UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? FirstRun.listens {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
            isAsleep = false
            refresh()
            if isEnabled { idle.restart() } else { idle.stop() }
        }
    }
    /// Listening stopped by itself after a quiet while (IdleClock); a key, a click or Siri wakes it.
    private(set) var isAsleep = false
    /// Minutes of quiet before listening stops; 0 never.
    var idleMinutes = IdleClock.minutes() {
        didSet {
            UserDefaults.standard.set(idleMinutes, forKey: IdleClock.key)
            applyIdle()
        }
    }
    /// Calmer on battery: listening stops sooner (BatteryCalm.idle).
    var calm = false {
        didSet { if calm != oldValue { applyIdle() } }
    }
    /// The quiet time in use now: the choice, shortened while calm.
    var effectiveIdleMinutes: Int { BatteryCalm.idle(chosen: idleMinutes, calm: calm) }

    private func applyIdle() {
        idle.minutes = effectiveIdleMinutes
        if isEnabled, !isAsleep { idle.restart() }
    }

    @ObservationIgnored private lazy var idle: IdleClock = {
        let clock = IdleClock(minutes: effectiveIdleMinutes)
        clock.isBusy = { [weak self] in
            guard let self else { return false }
            return self.isTalking || self.waiting != nil || self.expectsOrder || self.lesson != nil || self.isAnswering()
        }
        clock.onIdle = { [weak self] in self?.fallAsleep() }
        return clock
    }()

    private func fallAsleep() {
        guard isEnabled, !isAsleep else { return }
        log("asleep: \(effectiveIdleMinutes) minutes without a conversation\(calm ? " (calmer on battery)" : "")")
        isAsleep = true
        refresh()
    }

    /// Listening again after it stopped by itself, counting the quiet time afresh.
    func wakeUp() {
        guard isAsleep else { return }
        log("awake")
        isAsleep = false
        refresh()
        idle.restart()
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
    @ObservationIgnored private var nameLearner = NameLearner()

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
    private(set) var isTalking = false {
        didSet {
            listener.hearsEverything = isTalking
            if isTalking != oldValue {
                cancelsEcho(isTalking)
                if isTalking, Self.hearsBetter {
                    if SecondEar.shared.onLog == nil, Self.logFile != nil {
                        SecondEar.shared.onLog = { line in Task { @MainActor [weak self] in self?.log("second ear: " + line) } }
                    }
                    Task { [weak self] in
                        await SecondEar.shared.warm()
                        self?.log("second ear: " + (SecondEar.shared.problem ?? "ready"))
                    }
                }
                onTalking?(isTalking)
            }
        }
    }
    /// A conversation began or ended (music waits meanwhile).
    @ObservationIgnored var onTalking: ((Bool) -> Void)?
    /// Called by a double click or by Siri: the microphone runs for this conversation only.
    @ObservationIgnored private var isCalled = false
    @ObservationIgnored private var lastAnswer = ""
    /// Music was asked for: it starts once the conversation is over, so that ends with this answer.
    @ObservationIgnored var endsAfterAnswer = false
    @ObservationIgnored private var sameAnswers = 0

    /// Starts a conversation without the wake word.
    func talk() {
        // Never silently: say why the key did nothing.
        if !othersRecord.isEmpty { log("talk: another app is recording (\(othersRecord.joined(separator: ", ")))"); onBusyMicrophone?(othersRecord) }
        guard !isLocked, !isPaused, lesson == nil, othersRecord.isEmpty else { return }
        // A key, a click or Siri: listening comes back for good, not only for this conversation.
        if isAsleep { log("awake"); isAsleep = false }
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        switch FirstRun.keyPress(allowed: status == .notDetermined ? nil : status == .authorized) {
        case .listen: break
        case .ask:
            log("talk: asking macOS for the microphone")
            askForMicrophone { [weak self] allowed in
                guard let self else { return }
                // The answer may come after the conversation gave up waiting: a yes opens it again, a no is told.
                if allowed { if !self.isTalking { self.talk() } } else { self.giveUp(); self.onCannotListen?(.microphoneDenied) }
            }
        case .blocked:
            log("talk: macOS does not allow the microphone")
            onCannotListen?(.microphoneDenied)
            return
        }
        isCalled = true
        isTalking = true
        repeats = 0
        Self.play("Pop")
        refresh()
        wait()
    }

    /// The talk key: starts a conversation, or ends the one that is open.
    func toggleTalk() {
        guard isTalking else { return talk() }
        log("talk key: bye")
        onInterrupt?()
        end()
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
    /// The talk key was pressed but listening cannot start: told why, to show it.
    @ObservationIgnored var onCannotListen: ((VoiceError) -> Void)?
    /// The talk key was pressed while another app records (a call): told which, to show it.
    @ObservationIgnored var onBusyMicrophone: (([String]) -> Void)?

    /// The voice key is held.
    @ObservationIgnored var isPaused = false { didSet { if isPaused != oldValue { refresh() } } }
    @ObservationIgnored private var isLocked = false
    @ObservationIgnored private let listener = WakeListener()
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var restart: Task<Void, Never>?
    @ObservationIgnored private var hasAnswered = false
    /// Another app records from a microphone (dictation, a call): what is said is for it, not Chirkut.
    @ObservationIgnored private(set) var othersRecord: [String] = []
    @ObservationIgnored private var watchingOthers: Task<Void, Never>?

    /// Looked at once a second while listening: macOS tells no one when an app starts recording.
    private func watchOthers() {
        watchingOthers?.cancel()
        watchingOthers = Task { [weak self] in
            while !Task.isCancelled {
                let now = await Task.detached { OtherRecorders.now() }.value
                guard let self, !Task.isCancelled else { return }
                if now != self.othersRecord {
                    self.log("others recording: \(now)")
                    if self.othersRecord.isEmpty, !now.isEmpty { self.giveUp() }
                    self.othersRecord = now
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// For the length of a conversation, hearing and speaking go through one engine that takes
    /// Chirkut's own voice out of what the microphone hears: the user can talk over it.
    private func cancelsEcho(_ on: Bool) {
        holdTimer?.cancel()
        holdTimer = nil
        bargeIn = nil
        if on {
            guard listener.isRunning else { return }
            // Said, not silent: without it Chirkut hears its own voice and only its name or "stop" can cut in.
            if let why = DuplexAudio.whyNotPossible { log("echo cancelling off: \(why); only its name or stop interrupts"); return }
            do { try DuplexAudio.shared.start(); listener.useDuplex(true); log("echo cancelling on") } catch { log("echo cancelling failed: \(error)") }
        } else {
            listener.useDuplex(false)
            DuplexAudio.shared.stop()
        }
    }

    /// The user started talking while Chirkut speaks: it waits. Words follow, and the answer stops
    /// for them; none do (a cough, "hmm"), and it goes on.
    @ObservationIgnored private var holdTimer: Task<Void, Never>?
    static let holdSeconds = 1.5
    private func voiceStarted() {
        guard isTalking, listener.isDuplex, DuplexAudio.shared.isSpeaking else { return }
        log("voice over the answer: holding")
        DuplexAudio.shared.hold(true)
        holdTimer?.cancel()
        holdTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.holdSeconds))
            guard !Task.isCancelled, let self else { return }
            self.log("no words: going on")
            self.holdTimer = nil
            DuplexAudio.shared.hold(false)
        }
    }

    /// A sentence said over the answer, being judged.
    @ObservationIgnored private var bargeIn: String?
    /// Called with it: answer `takeOver` or `goOn`.
    @ObservationIgnored var onBargeIn: ((String) -> Void)?

    /// It was for Chirkut: the answer stops and the sentence is the next order.
    func takeOver(as order: String? = nil) {
        guard let said = bargeIn else { return }
        bargeIn = nil
        log("interrupted by: \(said)")
        onInterrupt?()
        act(order ?? said, wasCalled: true)
    }

    /// It was for someone else: the answer goes on where it was.
    func goOn() {
        guard bargeIn != nil else { return }
        bargeIn = nil
        log("not for it: going on")
        DuplexAudio.shared.hold(false)
    }

    func start() {
        listener.onEvent = { [weak self] event in self?.hear(event) }
        listener.onVoice = { [weak self] in self?.voiceStarted() }
        listener.onSilent = { [weak self] in
            guard let self else { return }
            self.log("the microphone is silent")
            self.problem = Self.silentMicrophone
            self.onSilentMicrophone?()
        }
        DuplexAudio.shared.onChange = { [weak self] running in
            guard let self, !running, self.listener.isDuplex else { return }
            self.log("echo cancelling stopped")
            self.listener.useDuplex(false)
        }
        listener.onInterrupted = { [weak self] in self?.interrupted() }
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
        if isEnabled { idle.restart() }
    }

    static let micAskedKey = "voice.microphoneAsked"
    @ObservationIgnored nonisolated static let os = Logger(subsystem: "app.chirkut", category: "listening")

    /// macOS has a yes or no for the microphone, or setup has asked, or setup is done (FirstRun).
    var mayStartMicrophone: Bool {
        FirstRun.mayStartMicrophone(asked: UserDefaults.standard.bool(forKey: Self.micAskedKey),
                                    answered: AVCaptureDevice.authorizationStatus(for: .audio) != .notDetermined,
                                    setupDone: UserDefaults.standard.bool(forKey: OnboardingView.completedKey))
    }

    /// Setup's "Allow microphone": macOS asks, then listening starts if the answer is yes.
    func askForMicrophone(then answered: (@MainActor @Sendable (Bool) -> Void)? = nil) {
        UserDefaults.standard.set(true, forKey: Self.micAskedKey)
        AVCaptureDevice.requestAccess(for: .audio) { allowed in
            Task { @MainActor [weak self] in self?.refresh(); answered?(allowed) }
        }
    }

    /// Setup finished: start listening if it is on and was waiting for that.
    func setupFinished() { refresh() }

    private func refresh() {
        guard ((isEnabled && !isAsleep) || lesson != nil || isCalled), !isPaused, !isLocked, mayStartMicrophone else {
            restart?.cancel()
            giveUp()
            listener.stop()
            watchingOthers?.cancel()
            othersRecord = []
            return
        }
        guard !listener.isRunning else { return }
        watchOthers()
        Task {
            do {
                try await listener.start()
                problem = nil
                needsModel = false
            } catch {
                if case .needsModel? = error as? VoiceError { needsModel = true }
                problem = (error as? VoiceError) == .noMicrophone ? "Hey Chirkut listens with your Mac's own microphone, and it is not available (is the lid closed?)." : (error as? LocalizedError)?.errorDescription ?? "\(error)"
                lesson = nil
                // Called just now, and nothing can be heard: end it and say why, instead of ten silent seconds.
                if isCalled, isTalking, let why = error as? VoiceError {
                    log("talk: cannot listen: \(why)")
                    giveUp()
                    onCannotListen?(why)
                }
            }
        }
    }

    @ObservationIgnored private var recovery = MicRecovery()
    static let relaunchedKey = "voice.relaunchedForMicrophone"
    static let stuckMicrophone = "The microphone stopped working after your Mac slept. Quit Chirkut and open it again."

    /// The microphone or recogniser failed: try again, or, when the microphone is stuck after
    /// sleep, start Chirkut afresh (see MicRecovery).
    private func interrupted() {
        let why = listener.lastProblem
        log("interrupted: " + why)
        let last = UserDefaults.standard.object(forKey: Self.relaunchedKey) as? Date
        switch recovery.failed(why, at: .now, lastRelaunch: last) {
        case .retry:
            startAgain()
        case .relaunch:
            log("microphone stuck after sleep: relaunching")
            UserDefaults.standard.set(Date.now, forKey: Self.relaunchedKey)
            Relaunch.now()
        case .giveUp:
            log("microphone stuck after sleep: relaunched recently, giving up")
            listener.stop()
            problem = Self.stuckMicrophone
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
    /// The last download's failure, in words. Kept apart from `problem`, which the next start
    /// rewrites: a failed download used to vanish behind "not on this Mac yet" (2026-12-11).
    private(set) var downloadProblem: String?
    /// "English (US)" while it stands in for the Mac's language, whose model is not installed.
    private(set) var standIn: (using: String, for: String)?

    /// Both of Apple's speech models for the person's language. Async so Settings can refresh after.
    func download() async {
        isDownloading = true
        downloadProblem = nil
        Self.os.info("speech model download: started for \(VoiceInput.preferredLocale.identifier, privacy: .public)")
        do {
            try await WakeListener.downloadModel()
            problem = nil
            needsModel = false
            Self.os.info("speech model download: installed")
        } catch {
            downloadProblem = error.localizedDescription
            Self.os.info("speech model download: failed: \(error.localizedDescription, privacy: .public)")
        }
        isDownloading = false
        if downloadProblem == nil { await languageChanged() } else { refresh(); await updateStandIn() }
    }

    /// A different language was picked, or its model just arrived: listen with the right model
    /// now. A running listener kept the stand-in until it next restarted.
    func languageChanged() async {
        if listener.isRunning { listener.stop() }
        needsModel = false
        problem = nil
        refresh()
        await updateStandIn()
    }

    func download() { Task { await download() } }

    /// Whether another model of the same language is standing in, for Settings to say so.
    func updateStandIn() async {
        let choice = await SpeechLanguage.forDictation()
        standIn = choice.standsInFor.map { (VoiceInput.displayName(choice.use), VoiceInput.displayName($0)) }
    }

    // MARK: Teaching

    func teach() { giveUp(); isAsleep = false; lesson = []; problem = nil; lastHeard = nil; justLearned = false; refresh() }
    func stopTeaching() { lesson = nil; refresh(); if isEnabled { idle.restart() } }

    func forget() {
        learned = []
        justLearned = false
        UserDefaults.standard.removeObject(forKey: WakeMatcher.learnedKey)
        UserDefaults.standard.removeObject(forKey: NameLearner.missesKey)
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
    func log(_ text: @autoclosure () -> String) {
        guard let path = Self.logFile else { return }
        let line = "\(Date().formatted(date: .omitted, time: .standard)) \(text())\n"
        if let file = FileHandle(forWritingAtPath: path) { file.seekToEndOfFile(); file.write(Data(line.utf8)); try? file.close() } else { try? line.write(toFile: path, atomically: true, encoding: .utf8) }
    }

    static let silentMicrophone = "Chirkut hears nothing at all: the microphone is muted, or the lid is closed."
    /// The microphone gave exact silence for a while: tell the user once.
    @ObservationIgnored var onSilentMicrophone: (() -> Void)?

    private func hear(_ event: WakeListener.Event) {
        if problem == Self.silentMicrophone { problem = nil }
        log("\(event) answering=\(isAnswering()) open=\(waiting != nil) talking=\(isTalking) clean=\(listener.isEchoFree) quiet=\(isQuietAround())")
        guard !isDeaf(), othersRecord.isEmpty else { return }
        if isWatched {
            let text = switch event { case .heard(let text), .pause(let text): text.trimmingCharacters(in: .whitespaces) }
            lastHeard = (text, WakeMatcher(learned: learned).command(in: text) != nil)
        }
        if lesson != nil { if case .pause(let said) = event { learn(said) }; return }
        let matcher = WakeMatcher(learned: learned)
        if isAnswering() || holdTimer != nil || bargeIn != nil {
            let text = switch event { case .heard(let text), .pause(let text): text }
            let named = matcher.command(in: text) != nil
            // Echo cancelling, and it is holding its voice for someone: let the whole sentence come,
            // then the brain decides whether it was for Chirkut. Others in the room talk too
            // (2026-12-09: "Usman baat hua" stopped an answer).
            if !named, !Self.isStop(text), !Self.isGoodbye(text), listener.isDuplex, holdTimer != nil || bargeIn != nil {
                guard !WakeMatcher.isEcho(text, of: saying()) else { return }
                if case .pause(let said) = event, bargeIn == nil, said.split(separator: " ").count >= 2 {
                    holdTimer?.cancel(); holdTimer = nil
                    bargeIn = said
                    log("judging over the answer: \(said)")
                    // Dictation often misses the name ("okay Chico, go to left" was judged not for it,
                    // 2026-12-09); the second recogniser hears it, and then it is an interruption.
                    let audio = listener.lastPhrase
                    if Self.hearsBetter, audio.count >= 8000 {
                        Task { [weak self] in
                            let text = await SecondEar.shared.transcribe(audio)
                            guard let self, self.bargeIn == said else { return }
                            if let text, let after = WakeMatcher().command(in: text) {
                                self.log("second ear heard its name: \(text)")
                                // Dictation's words without the misheard name ("okay Chico, go to left").
                                let order = WakeMatcher.guesses(in: said).first ?? (after.isEmpty ? said : after)
                                return self.takeOver(as: order)
                            }
                            self.onBargeIn?(said)
                        }
                    } else { onBargeIn?(said) }
                } else if bargeIn == nil { voiceStarted() }
                return
            }
            if listener.isDuplex, !named, !Self.isStop(text), !Self.isGoodbye(text) { return }
            guard named || isInterruption(text) else { return }
            if matcher.command(in: text) != nil { answer() }
            log("interrupted by: \(text)")
            holdTimer?.cancel(); holdTimer = nil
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
            spokeEnd = .now
            let rest = WakeMatcher.afterCall(said)
            let called = matcher.command(in: said) ?? (wasNamed ? rest : nil) ?? WakeMatcher.guesses(in: said).first { if case .character? = SpokenCommand.parse($0) { true } else { false } }
            if called != nil { answer(); repeats = 0; begun = "" }
            // A call that did not wake it, then one that did: after twice, that miss is a call too.
            if called == nil, waiting == nil, !isTalking { nameLearner.missed(said) }
            if called != nil, let phrase = nameLearner.woke(), !learned.contains(phrase) {
                learned.append(phrase)
                UserDefaults.standard.set(learned, forKey: WakeMatcher.learnedKey)
                log("learned the call: \(phrase)")
            }
            hasAnswered = false
            wasNamed = false
            if called == "" { return wait() }
            if called == nil { guard waiting != nil, !isNoise(said) || !begun.isEmpty else { return } }
            let order = VoiceTranscript.join(begun, called ?? said), wasCalled = called != nil || expectsOrder
            let audio = listener.lastPhrase
            guard audio.count >= 8000, Self.hearsBetter || onlyMine else { return take(order, wasCalled: wasCalled) }
            // One sentence after another, in the order they were said.
            let before = looking
            looking = Task { [weak self, begun] in
                await before?.value
                guard let self, !Task.isCancelled else { return }
                self.calledBySecondEar = false
                guard let checked = await self.secondLook(order, audio: audio, wasCalled: wasCalled, named: called != nil, whole: begun.isEmpty) else { return self.ignored() }
                if self.calledBySecondEar { self.answer() }
                self.take(checked, wasCalled: wasCalled || self.calledBySecondEar)
            }
        }
    }

    // MARK: A second look at each sentence

    /// The second recogniser rewrites what was heard (it knows the name and Hinglish). On by
    /// default once it is installed.
    static let hearsBetterKey = "voice.secondEar"
    static var hearsBetter: Bool { SecondEar.hasRecogniser && (UserDefaults.standard.object(forKey: hearsBetterKey) as? Bool ?? true) }
    /// Sentences without its name count only in the user's voice. Learned from the times the user
    /// calls it by name, so there is nothing to record.
    static let onlyMineKey = "voice.onlyMine"
    var onlyMine = UserDefaults.standard.bool(forKey: onlyMineKey) {
        didSet { UserDefaults.standard.set(onlyMine, forKey: Self.onlyMineKey) }
    }
    /// Loaded on first need, not at launch: an older build kept it in the Keychain, and reading
    /// that at launch can wait on a password dialog (2026-12-11).
    private(set) var voiceProfile: VoiceProfile?
    /// The one load, shared: every caller waits for it, so nobody learns or judges a voice before
    /// the saved print is in (a second caller used to see none and could replace five prints with one).
    @ObservationIgnored private var voiceLoad: Task<VoiceProfile?, Never>?
    /// Off the main thread: moving an older print out of the Keychain can wait on a password
    /// dialog, which froze the app once (the second review, 2026-12-11).
    func loadVoiceProfile() async {
        if voiceLoad == nil { voiceLoad = Task.detached { VoiceProfile.load() } }
        guard let load = voiceLoad else { return }
        let loaded = await load.value
        // Still the current load: "Forget voice" meanwhile replaced it, and its result is dropped.
        if voiceProfile == nil, voiceLoad == load { voiceProfile = loaded }
    }
    /// Prints learned before sentences are judged by voice.
    static let printsWanted = 5, printsNeeded = 3
    @ObservationIgnored private var looking: Task<Void, Never>?
    /// The second recogniser found the name in the sentence just checked.
    @ObservationIgnored private var calledBySecondEar = false

    func forgetVoice() {
        VoiceProfile.forget()
        voiceProfile = nil
        // A load still waiting must not bring the forgotten print back.
        voiceLoad = Task { nil }
    }

    /// The sentence as Chirkut should take it, or nil when it was someone else's voice.
    private func secondLook(_ order: String, audio: [Float], wasCalled: Bool, named: Bool, whole: Bool) async -> String? {
        let seconds = Double(audio.count) / 16000
        if onlyMine, SecondEar.hasVoicePrint, let print = await SecondEar.shared.voicePrint(audio) {
            await loadVoiceProfile()
            if named, seconds >= 2, (voiceProfile?.prints.count ?? 0) < Self.printsWanted {
                var profile = voiceProfile ?? VoiceProfile(prints: [])
                profile.prints.append(VoiceProfile.normalised(print))
                try? profile.save()
                voiceProfile = profile
                log("learned the voice: \(profile.prints.count) of \(Self.printsWanted)")
            } else if !wasCalled, let profile = voiceProfile, profile.prints.count >= Self.printsNeeded {
                let verdict = profile.verdict(print, seconds: seconds)
                log(String(format: "voice %.2f: ", profile.score(print)) + "\(verdict)")
                if verdict == .someoneElse { return nil }
            }
        }
        // Stops and goodbyes are matched in the words dictation writes ("bye"); the second
        // recogniser writes Hindi letters ("बाय").
        // An order dictation already understands ("go left and sit") is left as it is.
        guard Self.hearsBetter, whole, !Self.isStop(order), !Self.isGoodbye(order), SpokenCommand.parse(order) == nil,
              let text = await SecondEar.shared.transcribe(audio) else { return order }
        log("second ear: \(text)")
        // It heard the name where dictation did not ("Hey Chutkoo" was "हे चिरकुट"): a call, whatever
        // the script. What follows comes from dictation when that is English.
        if !named, let after = WakeMatcher().command(in: text) {
            log("second ear heard its name")
            calledBySecondEar = true
            if SecondEar.prefersDictation(order, over: text) { return WakeMatcher.guesses(in: order).first ?? (after.isEmpty ? order : after) }
            return after.isEmpty ? order : after
        }
        guard !SecondEar.prefersDictation(order, over: text) else { log("second ear: English in Hindi letters, kept dictation's"); return order }
        // Far more words than dictation heard: it heard other talk too, or made some up
        // ("Chirkut, apa yang kita", 2026-12-09). Dictation's words are safer then.
        let ours = order.split(separator: " ").count, its = text.split(separator: " ").count
        guard its <= ours * 2 + 3 else { log("second ear: too long, kept dictation's"); return order }
        if named { return WakeMatcher().command(in: text).flatMap { $0.isEmpty ? nil : $0 } ?? order }
        return text
    }

    /// The user talking over the answer. Only when its own voice cannot be what is heard.
    private func isInterruption(_ text: String) -> Bool {
        guard isTalking, listener.isEchoFree, !WakeMatcher.isEcho(text, of: saying()) else { return false }
        // Held for the user's voice: two words are enough to show it was not a cough.
        let needed = holdTimer != nil && DuplexAudio.shared.isRunning ? 2 : 3
        return Self.isStop(text) || Self.isGoodbye(text) || text.split(separator: " ").count >= needed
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

    static func isStop(_ text: String) -> Bool { WakeMatcher.isStop(text) }
    static func isGoodbye(_ text: String) -> Bool { WakeMatcher.isGoodbye(text) }

    /// The last sentence was for someone else. After a few of those the user is busy with people.
    func ignored() {
        log("ignored")
        overheard += 1
        guard overheard < Self.overheardLimit else { return end() }
        keepOpen()
    }

    /// When the last sentence ended (dictation's pause), for timing what came of it in the log.
    @ObservationIgnored private var spokeEnd: ContinuousClock.Instant?

    /// Seconds since the sentence ended, or nil when there is none or it is too old to be the cause.
    private func sinceSpeech() -> String? {
        guard let spokeEnd, case let elapsed = ContinuousClock.now - spokeEnd, elapsed < .seconds(60) else { return nil }
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        return String(format: "%.2f s", seconds)
    }

    private static func memory() -> String {
        SecondEar.appMemory().map { "\($0 / 1_048_576) MB" } ?? "unknown"
    }

    /// A tool started. The first one after a sentence is logged with the time from the end of
    /// speech: the latency a computer-use agent lives by.
    func acted(_ tool: String) {
        guard Self.logFile != nil, let elapsed = sinceSpeech() else { return }
        spokeEnd = nil
        log("first action \(tool) \(elapsed) after speech; app memory \(Self.memory())")
    }

    /// Chirkut has answered: listen for what comes next.
    func answered(_ said: String = "") {
        lastSaid = said
        overheard = 0
        if let elapsed = sinceSpeech() {
            spokeEnd = nil
            log("answered \(elapsed) after speech, no action; app memory \(Self.memory())")
        } else {
            log("answered")
        }
        guard listener.isRunning, lesson == nil, isTalking else { endsAfterAnswer = false; return }
        if endsAfterAnswer { return end() }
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
        endsAfterAnswer = false
        let called = isCalled
        isCalled = false
        if called, !isEnabled { refresh() }
        // The quiet time counts from the end of each conversation.
        if isEnabled { idle.restart() }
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

    /// In a conversation the sound goes through the echo-cancelling engine, so the microphone does
    /// not take it for the user; otherwise it is an ordinary system sound.
    private static func play(_ name: String) {
        if DuplexAudio.shared.isRunning, let sound = chime(name) { return DuplexAudio.shared.chime(sound.samples, rate: sound.rate) }
        NSSound(named: NSSound.Name(name))?.play()
    }

    private static var chimes: [String: (samples: [Float], rate: Double)] = [:]
    private static func chime(_ name: String) -> (samples: [Float], rate: Double)? {
        if let known = chimes[name] { return known }
        guard let file = try? AVAudioFile(forReading: URL(fileURLWithPath: "/System/Library/Sounds/\(name).aiff")),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: buffer)) != nil, let data = buffer.floatChannelData?[0] else { return nil }
        let sound = (Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength))), file.processingFormat.sampleRate)
        chimes[name] = sound
        return sound
    }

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
