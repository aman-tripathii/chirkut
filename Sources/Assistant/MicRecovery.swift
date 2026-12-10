import Foundation

/// What to do when the microphone fails. After the Mac sleeps, macOS's capture layer inside a
/// running app can keep pointing the built-in microphone at a device with no input (seen
/// 2026-12-10: "Input render format: 0 ch, 0 Hz", then -10868 from _SelectDevice on every
/// retry). New capture sessions in the same process fail the same way; a fresh process works.
/// So a few of those failures in a row mean "start Chirkut again", at most once in a while.
public struct MicRecovery: Sendable {
    public enum Step: Equatable, Sendable {
        /// Try the microphone again in a moment.
        case retry
        /// Quit and reopen Chirkut.
        case relaunch
        /// Relaunching did not help recently: stop and tell the person.
        case giveUp
    }

    /// Core Audio's "format not supported", which is how the stale device shows itself.
    static let staleDevice = "-10868"
    /// Failures in a row before relaunching (retries come every 2 seconds).
    static let limit = 3
    /// A failure this long after the last one starts a new count: the microphone worked between.
    static let quiet: TimeInterval = 10
    /// Never relaunch twice within this long.
    public static let calm: TimeInterval = 5 * 60

    private var count = 0
    private var last: Date?

    public init() {}

    public mutating func failed(_ problem: String, at now: Date, lastRelaunch: Date?) -> Step {
        guard problem.contains(Self.staleDevice) else { count = 0; last = now; return .retry }
        if let last, now.timeIntervalSince(last) > Self.quiet { count = 0 }
        count += 1
        last = now
        guard count >= Self.limit else { return .retry }
        count = 0
        if let lastRelaunch, now.timeIntervalSince(lastRelaunch) < Self.calm { return .giveUp }
        return .relaunch
    }
}
