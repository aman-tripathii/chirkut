import Foundation

/// Settings › General › "Calmer on battery": on battery or in Low Power Mode, Chirkut does less.
/// Listening stops sooner after a quiet while, "Follow the real beat" pauses (no system audio
/// capture; the album-coloured rhythm bars keep moving, as Core Animation draws them for almost
/// nothing), and the character moves at half its frame rate.
/// Plugged in, everything is as chosen again.
public enum BatteryCalm {
    public static let key = "power.calmOnBattery"
    /// Minutes of quiet before listening stops, at most, while calm.
    public static let idleMinutes = 3
    /// The character's frame rate while calm, at most.
    public static let framesPerSecond = 12.0

    public static func isCalm(setting: Bool, onAdapter: Bool, lowPower: Bool) -> Bool {
        setting && (!onAdapter || lowPower)
    }

    /// The idle time to use: the person's choice, shortened while calm. "Never" (0) stays never:
    /// it was chosen on purpose.
    public static func idle(chosen: Int, calm: Bool) -> Int {
        calm && chosen > 0 ? min(chosen, idleMinutes) : chosen
    }

    public static func frames(_ wanted: Double, calm: Bool) -> Double {
        calm ? min(wanted, framesPerSecond) : wanted
    }
}
