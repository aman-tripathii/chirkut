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

/// Either Option key tapped twice in quick succession, both taps on the same key, like the
/// double-press that opens other assistants. One tap does nothing, so a stray Option press while
/// typing never starts talking.
public struct ModifierDoubleTap: Sendable {
    public static let leftOption: UInt16 = 58
    /// Most time from the first tap's release to the second tap's release.
    static let window = 0.45
    private var taps: [UInt16: ModifierTap]
    private var lastTap: (key: UInt16, at: Double)?

    public init(keys: [UInt16] = [ModifierDoubleTap.leftOption, ModifierTap.rightOption]) {
        taps = Dictionary(uniqueKeysWithValues: keys.map { ($0, ModifierTap(key: $0)) })
    }

    /// A modifier went down or up. True when that completes the second of two quick taps.
    public mutating func changed(key: UInt16, isDown: Bool, at time: Double) -> Bool {
        var tapped: UInt16?
        for (watched, var tap) in taps {
            if tap.changed(key: key, isDown: isDown, at: time) { tapped = watched }
            taps[watched] = tap
        }
        // Any other modifier in between breaks the pair.
        guard taps[key] != nil else { lastTap = nil; return false }
        guard let tapped else { return false }
        if let lastTap, lastTap.key == tapped, time - lastTap.at <= Self.window {
            self.lastTap = nil
            return true
        }
        lastTap = (tapped, time)
        return false
    }

    /// Any ordinary key: the taps so far no longer count.
    public mutating func otherKey() {
        for key in taps.keys { taps[key]?.otherKey() }
        lastTap = nil
    }
}
