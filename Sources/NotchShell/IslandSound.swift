import AppKit

/// Where the sound goes and how loud, for the Music tab. The app fills it in.
public struct IslandSound: Equatable, Sendable {
    public struct Output: Equatable, Sendable, Identifiable {
        public let id: UInt32
        public let name: String
        public let symbol: String
        public init(id: UInt32, name: String, symbol: String) { self.id = id; self.name = name; self.symbol = symbol }
    }

    public let outputs: [Output]
    public let current: UInt32?
    /// 0...1; nil when the device has no volume of its own.
    public let volume: Double?
    public init(outputs: [Output], current: UInt32?, volume: Double?) { self.outputs = outputs; self.current = current; self.volume = volume }

    public var output: Output? { outputs.first { $0.id == current } }

    public enum Order: Equatable, Sendable { case volume(Double), output(UInt32) }
}

/// A two-finger swipe over the Music tab skips a song: once per swipe, and only for a clearly sideways one.
struct SwipeSkip {
    enum Phase { case began, moved, ended }
    static let distance: CGFloat = 60
    private var x: CGFloat = 0, y: CGFloat = 0, done = false

    /// `dx`, `dy`: how far the fingers moved, right and down positive. Fingers to the left bring the next song.
    mutating func move(_ dx: CGFloat, _ dy: CGFloat, _ phase: Phase) -> IslandMedia.Action? {
        if phase == .began { self = SwipeSkip() }
        defer { if phase == .ended { self = SwipeSkip(); done = true } }
        guard !done else { return nil }
        x += dx; y += dy
        guard abs(x) >= Self.distance, abs(x) > 2 * abs(y) else { return nil }
        done = true
        return x < 0 ? .next : .previous
    }

    /// A trackpad swipe; a mouse wheel has no phase, and the glide after the fingers lift does not count.
    mutating func take(_ event: NSEvent) -> IslandMedia.Action? {
        guard event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty, !event.phase.isEmpty else { return nil }
        let phase: Phase = event.phase.contains(.began) ? .began : event.phase.isDisjoint(with: [.ended, .cancelled]) ? .moved : .ended
        // With natural scrolling the figures follow the fingers; without it they run the other way.
        let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        return move(event.scrollingDeltaX * sign, event.scrollingDeltaY * sign, phase)
    }
}
