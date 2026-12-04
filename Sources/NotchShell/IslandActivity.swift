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

    public init(id: String, leadingSymbol: String? = nil, leadingText: String? = nil,
                trailingText: String? = nil, trailingSymbol: String? = nil, tint: Tint = .neutral) {
        self.id = id
        self.leadingSymbol = leadingSymbol
        self.leadingText = leadingText
        self.trailingText = trailingText
        self.trailingSymbol = trailingSymbol
        self.tint = tint
    }

    /// The charging activity: "Charging" on the left, the level and a battery on the right.
    public static func charging(percent: Int) -> IslandActivity {
        let clamped = min(max(percent, 0), 100)
        let battery = switch clamped {
        case ..<13: "battery.0percent"
        case ..<38: "battery.25percent"
        case ..<63: "battery.50percent"
        case ..<88: "battery.75percent"
        default: "battery.100percent"
        }
        return IslandActivity(id: "charging", leadingSymbol: "bolt.fill", leadingText: "Charging",
                              trailingText: "\(clamped)%", trailingSymbol: battery, tint: .green)
    }
}
