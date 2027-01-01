import Foundation

/// A sideways live activity on the resting island (docs/NOTCH-V3.md, the Charging and download
/// images): something on the left of the cutout, something on the right, the cutout left clear.
/// It shows for a few seconds and goes; agents keep the compact slots the rest of the time.
public struct IslandActivity: Identifiable, Equatable, Sendable {
    public enum Tint: Equatable, Sendable { case neutral, green, orange, blue }

    public let id: String
    public let leadingSymbol: String?
    public let leadingText: String?
    public let trailingText: String?
    public let trailingSymbol: String?
    public let tint: Tint
    /// A battery drawn on the left, filled to this fraction (0...1), instead of a symbol and text.
    /// Such an activity is compact: short wings that hug the cutout.
    public var level: Double? = nil
    /// A thin bar on the right, filled to this fraction (0...1): the volume and the brightness.
    /// Compact too.
    public var bar: Double? = nil

    public var isCompact: Bool { level != nil || bar != nil }

    public init(id: String, leadingSymbol: String? = nil, leadingText: String? = nil,
                trailingText: String? = nil, trailingSymbol: String? = nil, tint: Tint = .neutral) {
        self.id = id
        self.leadingSymbol = leadingSymbol
        self.leadingText = leadingText
        self.trailingText = trailingText
        self.trailingSymbol = trailingSymbol
        self.tint = tint
    }

    /// The charging activity (2026-12-11, the wide "Charging ... 34%" read as empty and plain):
    /// a battery filling to the level, with a bolt, on the left; the percent on the right.
    public static func charging(percent: Int) -> IslandActivity {
        let clamped = min(max(percent, 0), 100)
        var activity = IslandActivity(id: "charging", trailingText: "\(clamped)%", tint: .green)
        activity.level = Double(clamped) / 100
        return activity
    }

    /// The Mac's volume after it changed: a speaker on the left, a bar on the right. Zero reads as muted.
    public static func volume(_ level: Double) -> IslandActivity {
        let level = min(max(level, 0), 1)
        let symbol = level == 0 ? "speaker.slash.fill" : level < 0.34 ? "speaker.wave.1.fill" : level < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
        var activity = IslandActivity(id: "volume", leadingSymbol: symbol)
        activity.bar = level
        return activity
    }

    /// The display's brightness after a brightness key.
    public static func brightness(_ level: Double) -> IslandActivity {
        let level = min(max(level, 0), 1)
        var activity = IslandActivity(id: "brightness", leadingSymbol: level < 0.5 ? "sun.min.fill" : "sun.max.fill")
        activity.bar = level
        return activity
    }
}

/// Decides when a reading of the Mac's volume is worth showing on the closed island: only a change
/// on the same device. The first reading and a switch to other speakers show nothing.
public struct VolumeWatch: Sendable {
    private var device: UInt32?
    private var level: Double?
    private var seen = false

    public init() {}

    /// Takes a reading; returns the level to show, or nil.
    public mutating func take(device: UInt32?, level: Double?) -> Double? {
        defer { self.device = device; self.level = level; seen = true }
        guard seen, device == self.device, let level, let before = self.level, abs(level - before) > 0.0005 else { return nil }
        return level
    }
}
