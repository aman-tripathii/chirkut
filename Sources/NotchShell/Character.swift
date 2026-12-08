import AppKit
import SwiftUI

/// Chirkut's character. On the island's black it always sits on its own paper-coloured card, so all
/// of it shows.
public enum CharacterPose: String, CaseIterable, Sendable {
    case sleeping, saluting, shocked, guarding, waving

    /// The artwork bundled in Contents/Resources/Character; nil in a bare debug build.
    @MainActor public var image: NSImage? {
        if let cached = Self.cache[self] { return cached }
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("Character/\(rawValue).jpg"),
              let image = NSImage(contentsOf: url) else { return nil }
        Self.cache[self] = image
        return image
    }

    @MainActor private static var cache: [CharacterPose: NSImage] = [:]
    static let paper = Color(red: 0.984, green: 0.918, blue: 0.827)
    static let ink = Color(red: 0.08, green: 0.065, blue: 0.055)
}

/// A pose on its card.
public struct CharacterCard: View {
    let image: NSImage
    let size: CGFloat

    public init(image: NSImage, size: CGFloat) {
        self.image = image
        self.size = size
    }

    public var body: some View {
        Image(nsImage: image).resizable().interpolation(.high)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .accessibilityHidden(true)
    }
}
