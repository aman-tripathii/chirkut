import Foundation

/// One modifier key tapped on its own: pressed and let go within a moment, with no other key in
/// between. Typing with it (⌥V) or holding it is no tap, so the key keeps its ordinary use.
public struct ModifierTap: Sendable {
    public static let rightOption: UInt16 = 61, rightCommand: UInt16 = 54
    public let key: UInt16
    static let longest = 0.4
    private var downAt: Double?, clean = false

    public init(key: UInt16) { self.key = key }

    /// A modifier went down or up (`at` in seconds). True when that completes a tap.
    public mutating func changed(key changedKey: UInt16, isDown: Bool, at time: Double) -> Bool {
        guard changedKey == key else { clean = false; return false }
        if isDown { downAt = time; clean = true; return false }
        defer { downAt = nil; clean = false }
        guard let downAt, clean else { return false }
        return time - downAt <= Self.longest
    }

    /// Any ordinary key while the modifier is down.
    public mutating func otherKey() { clean = false }
}
