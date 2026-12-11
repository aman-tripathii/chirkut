import Foundation

/// When "Hey Chirkut" stops listening by itself. The count starts when listening starts and again
/// each time a conversation ends; it never runs out in the middle of one, and music, television or
/// other people talking do not reset it (only talking with Chirkut does, through `restart`).
/// When it runs out the microphone is turned off; a key, a click or Siri wakes it (owner,
/// 2026-12-10: "turned off in 3 or 5 minutes when it is idle, not mid conversation").
@MainActor
public final class IdleClock {
    public static let key = "voice.idleMinutes"
    public static let choices = [0, 3, 5]

    /// Minutes of quiet before listening stops; 0 never. Three until the user chooses (FirstRun).
    public static func minutes(_ defaults: UserDefaults = .standard) -> Int {
        defaults.object(forKey: key) as? Int ?? FirstRun.idleMinutes
    }

    public var minutes: Int
    /// In a conversation, or about to be: the time running out then changes nothing.
    public var isBusy: () -> Bool = { false }
    public var onIdle: () -> Void = {}

    private let wait: (Duration) async -> Void
    private var task: Task<Void, Never>?
    private var generation = 0

    public init(minutes: Int, wait: @escaping (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.minutes = minutes
        self.wait = wait
    }

    /// Counts the full time again from now.
    public func restart() {
        stop()
        guard minutes > 0 else { return }
        generation += 1
        let mine = generation
        task = Task { [weak self, wait, minutes] in
            await wait(.seconds(minutes * 60))
            guard let self, self.generation == mine, !Task.isCancelled else { return }
            self.task = nil
            if !self.isBusy() { self.onIdle() }
        }
    }

    public func stop() {
        generation += 1
        task?.cancel()
        task = nil
    }
}
