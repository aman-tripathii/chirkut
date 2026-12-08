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
    @ObservationIgnored var onOrder: ((String) -> Void)?
    /// The voice key is listening instead.
    @ObservationIgnored var isDeaf: () -> Bool = { false }
    /// Chirkut is answering (thinking or talking): its name stops it, anything else is its own voice.
    @ObservationIgnored var isAnswering: () -> Bool = { false }
    @ObservationIgnored var onInterrupt: (() -> Void)?
    /// Seconds after an answer in which the next thing said needs no name.
    static let followUp = 8.0
    @ObservationIgnored private var isFollowUp = false
    /// What Chirkut said last, and how many follow-ups in a row came without its name. Its own
    /// voice once came back as the next question, 21 times (2026-12-08).
    @ObservationIgnored private var lastSaid = ""
    @ObservationIgnored private var nameless = 0
    static let namelessLimit = 2
    /// False while a song plays: its words would be taken for the user's.
    @ObservationIgnored var canFollowUp: () -> Bool = { true }

    /// The voice key is held.
    @ObservationIgnored var isPaused = false { didSet { if isPaused != oldValue { refresh() } } }
    @ObservationIgnored private var isLocked = false
    @ObservationIgnored private let listener = WakeListener()
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var restart: Task<Void, Never>?
    @ObservationIgnored private var hasAnswered = false

    func start() {
        listener.onEvent = { [weak self] event in self?.hear(event) }
        listener.onInterrupted = { [weak self] in self?.startAgain() }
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
        guard (isEnabled || lesson != nil), !isPaused, !isLocked else {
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

    private func hear(_ event: WakeListener.Event) {
        guard !isDeaf() else { return }
        if isWatched {
            let text = switch event { case .heard(let text), .pause(let text): text.trimmingCharacters(in: .whitespaces) }
            lastHeard = (text, WakeMatcher(learned: learned).command(in: text) != nil)
        }
        if lesson != nil { if case .pause(let said) = event { learn(said) }; return }
        let matcher = WakeMatcher(learned: learned)
        if isAnswering() {
            let text = switch event { case .heard(let text), .pause(let text): text }
            guard matcher.command(in: text) != nil else { return }
            answer()
            onInterrupt?()
        }
        switch event {
        case .heard(let text):
            if let order = matcher.command(in: text) { answer(); waiting?.cancel(); waiting = nil; onHearing?(order) } else if waiting != nil, !isFollowUp || text.split(separator: " ").count > 1 && !WakeMatcher.isEcho(text, of: lastSaid) { onHearing?(text.trimmingCharacters(in: .whitespaces)) }
        case .pause(let said):
            let called = matcher.command(in: said) ?? WakeMatcher.guesses(in: said).first { if case .character? = SpokenCommand.parse($0) { true } else { false } }
            if called != nil { answer() }
            hasAnswered = false
            if called == "" { return wait() }
            guard let order = called ?? (waiting != nil ? said.trimmingCharacters(in: .whitespaces) : nil) else { return }
            if called == nil, isFollowUp {
                // Its own answer through the speakers is no question.
                // One stray word ("of", "he") is noise, not a question.
                guard !WakeMatcher.isEcho(order, of: lastSaid), order.split(separator: " ").count >= 2 else { return }
                nameless += 1
            } else { nameless = 0 }
            waiting?.cancel()
            waiting = nil
            isFollowUp = false
            onOrder?(order)
        }
    }

    /// The answer has been given: for a few seconds the next thing said is taken as said to it.
    func answered(_ said: String = "") {
        lastSaid = said
        // After a few follow-ups without the name, it wants the name again.
        guard isEnabled, listener.isRunning, lesson == nil, nameless < Self.namelessLimit, canFollowUp() else { nameless = 0; return }
        waiting?.cancel()
        isFollowUp = true
        waiting = Task { [weak self] in
            // Its own last words are still in the air and in the recogniser.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self else { return }
            self.listener.forget()
            try? await Task.sleep(for: .seconds(Self.followUp))
            if !Task.isCancelled { self.giveUp() }
        }
    }

    /// One soft sound per call, so it is clear it heard its name even when the character is away.
    private func answer() {
        guard !hasAnswered else { return }
        hasAnswered = true
        Self.play("Pop")
    }

    private static func play(_ name: String) { NSSound(named: NSSound.Name(name))?.play() }

    /// Only its name so far: the next thing said within seven seconds is the order.
    private func wait() {
        isFollowUp = false
        onHearing?("")
        waiting?.cancel()
        waiting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(7))
            if !Task.isCancelled { self?.giveUp() }
        }
    }

    private func giveUp() {
        guard waiting != nil else { return }
        waiting?.cancel()
        waiting = nil
        // After a follow-up window the answer stays on screen.
        if !isFollowUp { onHearing?(nil) }
        isFollowUp = false
    }
}
