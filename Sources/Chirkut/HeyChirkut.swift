import AppKit
import Assistant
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
    private(set) var learned = UserDefaults.standard.stringArray(forKey: WakeMatcher.learnedKey) ?? []

    /// The order so far (nil once it is complete or given up), then the complete one.
    @ObservationIgnored var onHearing: ((String?) -> Void)?
    @ObservationIgnored var onOrder: ((String) -> Void)?
    /// True while Chirkut itself is talking, so it does not answer itself.
    @ObservationIgnored var isDeaf: () -> Bool = { false }

    /// The voice key is held.
    @ObservationIgnored var isPaused = false { didSet { if isPaused != oldValue { refresh() } } }
    @ObservationIgnored private var isLocked = false
    @ObservationIgnored private let listener = WakeListener()
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var restart: Task<Void, Never>?

    func start() {
        listener.onEvent = { [weak self] event in self?.hear(event) }
        listener.onInterrupted = { [weak self] in self?.startAgain() }
        for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            DistributedNotificationCenter.default().addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isLocked = locked; self?.refresh() }
            }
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

    func teach() { lesson = []; problem = nil; refresh() }
    func stopTeaching() { lesson = nil; refresh() }

    func forget() {
        learned = []
        UserDefaults.standard.removeObject(forKey: WakeMatcher.learnedKey)
    }

    private func learn(_ said: String) {
        guard let phrase = WakeMatcher.teachable(said) else { problem = "I heard \u{201C}\(said.trimmingCharacters(in: .whitespaces))\u{201D}. Say only: Hey Chirkut."; return }
        problem = nil
        lesson?.append(phrase)
        if !learned.contains(phrase) { learned.append(phrase) }
        UserDefaults.standard.set(learned, forKey: WakeMatcher.learnedKey)
        if lesson?.count == Self.lessons { stopTeaching() }
    }

    // MARK: Hearing

    private func hear(_ event: WakeListener.Event) {
        guard !isDeaf() else { return }
        if lesson != nil { if case .pause(let said) = event { learn(said) }; return }
        let matcher = WakeMatcher(learned: learned)
        switch event {
        case .heard(let text):
            if let order = matcher.command(in: text) { waiting?.cancel(); waiting = nil; onHearing?(order) } else if waiting != nil { onHearing?(text.trimmingCharacters(in: .whitespaces)) }
        case .pause(let said):
            let called = matcher.command(in: said)
            if called == "" { return wait() }
            guard let order = called ?? (waiting != nil ? said.trimmingCharacters(in: .whitespaces) : nil) else { return }
            waiting?.cancel()
            waiting = nil
            onOrder?(order)
        }
    }

    /// Only its name so far: the next thing said within seven seconds is the order.
    private func wait() {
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
        onHearing?(nil)
    }
}
