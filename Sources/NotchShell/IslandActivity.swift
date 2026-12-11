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

    public var isCompact: Bool { level != nil }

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
}
