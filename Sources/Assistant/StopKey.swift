import Foundation

/// Escape pressed twice, quickly: "stop everything" (the gesture OpenAI's Skydive uses; a common one). A single
/// Escape belongs to the app in front and does nothing here.
public struct DoubleTapDetector: Sendable {
    /// The second press must come within this many seconds of the first.
    public var window: TimeInterval
    private var last: TimeInterval?

    public init(window: TimeInterval = 0.4) { self.window = window }

    /// A press at `time`; true when it completes a double tap (which then starts over).
    public mutating func press(at time: TimeInterval) -> Bool {
        if let last, time - last <= window {
            self.last = nil
            return true
        }
        last = time
        return false
    }

    /// Another key between the two presses breaks the pair.
    public mutating func other() { last = nil }
}
