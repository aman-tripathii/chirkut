import AppKit
import Observation

/// The Home tab's Focus timer: Focus or Break, minutes picked on the ruler, start, pause, five more minutes, reset.
/// The end is a date, so the timer keeps time while the island is closed.
@MainActor
@Observable
package final class FocusTimer {
    package enum Mode: String { case focus, rest }

    package static let range = 1...90
    /// What "+5 min" adds, and the longest a run can grow to.
    package static let extra = 5
    static let longest: TimeInterval = 180 * 60
    static let minutesKey = "home.focus.minutes", soundKey = "home.focus.sound", awakeKey = "home.focus.awake"

    package private(set) var mode: Mode = .focus
    package private(set) var minutes: [Mode: Int] = [.focus: 25, .rest: 5]
    package private(set) var endsAt: Date? { didSet { updateAwake() } }
    /// Seconds left while paused.
    package private(set) var pausedLeft: TimeInterval?
    package var soundOn: Bool {
        didSet { defaults.set(soundOn, forKey: Self.soundKey) }
    }
    /// The Mac and its display stay awake while the timer runs. Off until the user turns it on.
    package var keepsAwake: Bool {
        didSet { defaults.set(keepsAwake, forKey: Self.awakeKey); updateAwake() }
    }
    /// Called when a run reaches zero, with the mode that finished.
    @ObservationIgnored package var onFinish: ((Mode) -> Void)?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    /// The minutes when a ruler drag began.
    @ObservationIgnored package var dragStart: Int?

    @ObservationIgnored package var isQuiet: () -> Bool = { false }
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let stayAwake: @MainActor (Bool) -> Void
    @ObservationIgnored private(set) var isAwakeHeld = false

    package init(defaults: UserDefaults = .standard, stayAwake: @escaping @MainActor (Bool) -> Void = Awake().hold) {
        self.defaults = defaults
        self.stayAwake = stayAwake
        soundOn = defaults.object(forKey: Self.soundKey) as? Bool ?? true
        keepsAwake = defaults.bool(forKey: Self.awakeKey)
        if let stored = defaults.dictionary(forKey: Self.minutesKey) as? [String: Int] {
            for (key, value) in stored { if let mode = Mode(rawValue: key) { minutes[mode] = value } }
        }
    }

    package var isRunning: Bool { endsAt != nil }
    package var isPaused: Bool { pausedLeft != nil }
    package var selectedMinutes: Int { minutes[mode] ?? 25 }

    package func left(at now: Date) -> TimeInterval {
        if let endsAt { return max(0, endsAt.timeIntervalSince(now)) }
        return pausedLeft ?? TimeInterval(selectedMinutes * 60)
    }

    package func setMinutes(_ value: Int) {
        guard !isRunning else { return }
        minutes[mode] = min(max(value, Self.range.lowerBound), Self.range.upperBound)
        pausedLeft = nil
        defaults.set(Dictionary(uniqueKeysWithValues: minutes.map { ($0.key.rawValue, $0.value) }), forKey: Self.minutesKey)
    }

    package func select(_ mode: Mode) {
        guard !isRunning, mode != self.mode else { return }
        self.mode = mode
        pausedLeft = nil
    }

    package func startOrPause(now: Date = Date()) {
        if let endsAt {
            pausedLeft = max(0, endsAt.timeIntervalSince(now))
            self.endsAt = nil
            ticker?.cancel()
        } else {
            run(for: pausedLeft ?? TimeInterval(selectedMinutes * 60), now: now)
        }
    }

    /// Five more minutes for this run only; the minutes picked on the ruler stay as they were.
    package func extend(now: Date = Date()) {
        guard isRunning || isPaused else { return }
        let more = min(left(at: now) + TimeInterval(Self.extra * 60), Self.longest)
        if isRunning { run(for: more, now: now) } else { pausedLeft = more }
    }

    /// Five more minutes of what just finished, from its banner. Not once something else was started.
    package func goOn(with finished: Mode, now: Date = Date()) {
        guard !isRunning, !isPaused else { return }
        mode = finished
        run(for: TimeInterval(Self.extra * 60), now: now)
    }

    package func reset() {
        ticker?.cancel()
        endsAt = nil
        pausedLeft = nil
    }

    private func run(for seconds: TimeInterval, now: Date) {
        pausedLeft = nil
        endsAt = now.addingTimeInterval(seconds)
        ticker?.cancel()
        ticker = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.finish()
        }
    }

    func finish() {
        let finished = mode
        ticker?.cancel()
        endsAt = nil
        pausedLeft = nil
        mode = finished == .focus ? .rest : .focus
        if soundOn, !isQuiet() { NSSound(named: NSSound.Name("Glass"))?.play() }
        onFinish?(finished)
    }

    private func updateAwake() {
        let wanted = keepsAwake && isRunning
        guard wanted != isAwakeHeld else { return }
        isAwakeHeld = wanted
        stayAwake(wanted)
    }

    package static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.up))
        return total >= 3600 ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60) : String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Asks macOS not to sleep the Mac or its display by itself. Closing the lid still does, and macOS drops the request
/// when Chirkut quits.
@MainActor
package final class Awake {
    private var activity: NSObjectProtocol?
    package init() {}

    package func hold(_ on: Bool) {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = on ? ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .idleSystemSleepDisabled], reason: "Focus timer") : nil
    }
}
