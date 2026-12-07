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

/// The face on a small card, for the closed island: too small for the artwork. Its eyes say how the
/// agents are doing. Only the working face moves, one still pose every second and a half, so it
/// costs next to nothing.
struct CharacterFace: View {
    enum Look: Equatable {
        /// Pupils moved by this share of the room they have, -1...1.
        case open(x: CGFloat, y: CGFloat)
        case wide, happy, closed, shocked
    }

    let status: IslandItem.Status
    var size: CGFloat = 19

    /// Where the working face looks, in turn; a blink among them.
    static let glances: [Look] = [.open(x: 0.8, y: -0.5), .open(x: 0.8, y: 0.3), .open(x: -0.8, y: 0.2), .closed,
                                  .open(x: 0, y: 0.8), .open(x: -0.6, y: -0.6)]

    static func look(_ status: IslandItem.Status, at date: Date) -> Look {
        switch status {
        case .working: glances[Int(date.timeIntervalSinceReferenceDate / 1.5) % glances.count]
        case .needsYou: .wide
        case .done: .happy
        case .failed: .shocked
        case .idle: .closed
        }
    }

    var body: some View {
        Group {
            if status == .working, IslandStyle.current.motion != .off {
                TimelineView(.periodic(from: .now, by: 1.5)) { Face(look: Self.look(status, at: $0.date)) }
            } else {
                Face(look: status == .working ? Self.glances[0] : Self.look(status, at: .now))
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private var label: String {
        switch status {
        case .working: "Working"
        case .needsYou: "Needs you"
        case .done: "Done"
        case .failed: "Stopped by an error"
        case .idle: "Idle"
        }
    }

    private struct Face: View {
        let look: Look

        var body: some View {
            Canvas { context, canvas in
                // Drawn on a 20-point grid.
                context.scaleBy(x: canvas.width / 20, y: canvas.height / 20)
                let ink = GraphicsContext.Shading.color(CharacterPose.ink), paper = GraphicsContext.Shading.color(CharacterPose.paper)
                context.fill(Path(roundedRect: CGRect(x: 0, y: 0, width: 20, height: 20), cornerRadius: 5, style: .continuous), with: paper)
                var hair = Path()
                hair.move(to: CGPoint(x: 9.6, y: 8))
                hair.addLine(to: CGPoint(x: 10.8, y: 6.2))
                hair.addCurve(to: CGPoint(x: 9.2, y: 3.6), control1: CGPoint(x: 8.4, y: 6), control2: CGPoint(x: 7.8, y: 4.4))
                hair.addCurve(to: CGPoint(x: 14, y: 3.6), control1: CGPoint(x: 11, y: 1.8), control2: CGPoint(x: 13.8, y: 1.9))
                hair.addCurve(to: CGPoint(x: 9, y: 4.7), control1: CGPoint(x: 14, y: 5.4), control2: CGPoint(x: 11, y: 5.6))
                context.stroke(hair, with: ink, style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
                context.fill(Path(roundedRect: CGRect(x: 1.6, y: 7.4, width: 16.8, height: 11), cornerRadius: 5.5, style: .continuous), with: ink)
                eye(context, CGPoint(x: 6.5, y: 12.9), 3.3, paper, ink)
                eye(context, CGPoint(x: 13.4, y: 12.6), 2.9, paper, ink)
            }
        }

        private func eye(_ context: GraphicsContext, _ center: CGPoint, _ radius: CGFloat,
                         _ paper: GraphicsContext.Shading, _ ink: GraphicsContext.Shading) {
            func circle(_ c: CGPoint, _ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)) }
            func lid(up: Bool) {
                var arc = Path()
                let bend: CGFloat = up ? -2.6 : 2.6, y = center.y + (up ? 1 : -0.4)
                arc.move(to: CGPoint(x: center.x - radius * 0.8, y: y))
                arc.addQuadCurve(to: CGPoint(x: center.x + radius * 0.8, y: y), control: CGPoint(x: center.x, y: y + bend))
                context.stroke(arc, with: paper, style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
            }
            switch look {
            case .open(let x, let y):
                context.fill(circle(center, radius), with: paper)
                let room = radius - 1.5
                context.fill(circle(CGPoint(x: center.x + x * room, y: center.y + y * room), 1.4), with: ink)
            case .wide:
                context.fill(circle(center, radius + 0.4), with: paper)
                context.fill(circle(center, 1.7), with: ink)
            case .shocked:
                context.fill(circle(center, radius + 0.4), with: paper)
                context.fill(circle(center, 0.7), with: ink)
            case .happy: lid(up: true)
            case .closed: lid(up: false)
            }
        }
    }
}
