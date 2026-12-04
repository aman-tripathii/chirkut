import SwiftUI

/// The island's outline: flush with the top edge, its top corners flaring outward into the menu bar
/// (a concave shoulder), its bottom corners round. The box and both radii animate together, so the
/// shape grows without stretching what is drawn inside it (docs/NOTCH-V3.md, Shell).
struct IslandShape: Shape {
    var bottomRadius: CGFloat
    /// Width of each concave shoulder; the body is `rect.width - 2 * shoulder` wide.
    var shoulder: CGFloat
    /// Rounds the top corners too: the floating card on a screen without a notch. Shoulders are
    /// ignored then.
    var topRadius: CGFloat = 0

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat> {
        get { AnimatablePair(AnimatablePair(bottomRadius, shoulder), topRadius) }
        set { bottomRadius = newValue.first.first; shoulder = newValue.first.second; topRadius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        if topRadius > 0 {
            let top = min(topRadius, rect.height / 2, rect.width / 2)
            let bottom = min(bottomRadius, rect.height / 2, rect.width / 2)
            return Path(roundedRect: rect, cornerRadii: RectangleCornerRadii(
                topLeading: top, bottomLeading: bottom, bottomTrailing: bottom, topTrailing: top), style: .continuous)
        }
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
    /// The floating card: no camera to hide, so the wash is even and the rim goes all round.
    var floating = false
    /// At rest the island is solid black like the hardware notch, so the lyric line under it reads
    /// over any window; the glass shows only when it is open.
    var solid = false

    /// Settings › Appearance: the theme, and how much wallpaper the lower half lets through.
    private var appearance: IslandAppearance { IslandStyle.current }

    var body: some View {
        ZStack {
            if appearance.theme == .black || solid {
                shape.fill(.black)
            } else {
                let clarity = min(max(appearance.glassClarity, 0), 1)
                let tint: Color = appearance.theme == .tinted ? appearance.accent.color.opacity(0.35) : .black.opacity(0.35)
                Color.clear.glassEffect(.regular.tint(tint), in: shape)
                shape.fill(LinearGradient(
                    stops: floating ? [
                        .init(color: .black.opacity(1 - 0.45 * clarity), location: 0),
                        .init(color: .black.opacity(1 - 0.75 * clarity), location: 1),
                    ] : [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: 0.28),
                        .init(color: .black.opacity(1 - 0.5 * clarity), location: 0.7),
                        .init(color: .black.opacity(1 - 0.9 * clarity), location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom))
            }
            shape.stroke(LinearGradient(
                stops: floating ? [
                    .init(color: .white.opacity(0.22), location: 0),
                    .init(color: .white.opacity(0.1), location: 0.5),
                    .init(color: .white.opacity(0.2), location: 1),
                ] : [
                    .init(color: .white.opacity(0), location: 0),
                    .init(color: .white.opacity(0), location: 0.45),
                    .init(color: .white.opacity(0.22), location: 1),
                ],
                startPoint: .top, endPoint: .bottom), lineWidth: 1)
        }
    }
}
