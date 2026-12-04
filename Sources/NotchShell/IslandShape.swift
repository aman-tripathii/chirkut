import SwiftUI

/// The island's outline: flush with the top edge, its top corners flaring outward into the menu bar
/// (a concave shoulder), its bottom corners round. The box and both radii animate together, so the
/// shape grows without stretching what is drawn inside it (docs/NOTCH-V3.md, Shell).
struct IslandShape: Shape {
    var bottomRadius: CGFloat
    /// Width of each concave shoulder; the body is `rect.width - 2 * shoulder` wide.
    var shoulder: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(bottomRadius, shoulder) }
        set { bottomRadius = newValue.first; shoulder = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let s = min(shoulder, rect.width / 4, rect.height / 2)
        let bodyWidth = rect.width - 2 * s
        let r = max(0, min(bottomRadius, bodyWidth / 2, rect.height - s))
        let left = rect.minX + s, right = rect.maxX - s
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: left, y: rect.minY + s), control: CGPoint(x: left, y: rect.minY))
        path.addLine(to: CGPoint(x: left, y: rect.maxY - r))
        path.addQuadCurve(to: CGPoint(x: left + r, y: rect.maxY), control: CGPoint(x: left, y: rect.maxY))
        path.addLine(to: CGPoint(x: right - r, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: right, y: rect.maxY - r), control: CGPoint(x: right, y: rect.maxY))
        path.addLine(to: CGPoint(x: right, y: rect.minY + s))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: right, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

/// The open island's material (docs/NOTCH-V3.md, Shell): Liquid Glass under a black wash that is
/// solid at the top, so the camera cutout disappears, and thins toward the bottom where the
/// wallpaper shows through; a thin light rim on the lower edge.
struct IslandGlass: View {
    let shape: IslandShape

    /// Settings › Appearance: the theme, and how much wallpaper the lower half lets through.
    private var appearance: IslandAppearance { IslandStyle.current }

    var body: some View {
        ZStack {
            if appearance.theme == .black {
                shape.fill(.black)
            } else {
                let clarity = min(max(appearance.glassClarity, 0), 1)
                let tint: Color = appearance.theme == .tinted ? appearance.accent.color.opacity(0.35) : .black.opacity(0.35)
                Color.clear.glassEffect(.regular.tint(tint), in: shape)
                shape.fill(LinearGradient(
                    stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: 0.28),
                        .init(color: .black.opacity(1 - 0.5 * clarity), location: 0.7),
                        .init(color: .black.opacity(1 - 0.9 * clarity), location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom))
            }
            shape.stroke(LinearGradient(
                stops: [
                    .init(color: .white.opacity(0), location: 0),
                    .init(color: .white.opacity(0), location: 0.45),
                    .init(color: .white.opacity(0.22), location: 1),
                ],
                startPoint: .top, endPoint: .bottom), lineWidth: 1)
        }
    }
}
