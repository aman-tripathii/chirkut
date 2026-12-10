import CoreGraphics

/// Where the Settings window opens: sized from the screen it opens on, never off that screen.
public enum SettingsWindowSize {
    /// The size the design was drawn at, and the smallest it still works at.
    public static let ideal = CGSize(width: 1080, height: 740)
    public static let minimum = CGSize(width: 680, height: 560)

    /// `visible` is the screen's usable area (below the menu bar, beside the Dock). A frame the
    /// user left last time is kept when it still fits; otherwise it is shrunk and moved onto the
    /// screen. With no saved frame the window takes the ideal size, at most 90% of the width and
    /// 80% of the height, and is centred.
    public static func frame(in visible: CGRect, saved: CGRect? = nil) -> CGRect {
        if let saved, visible.contains(saved) { return saved }
        let size: CGSize
        if let saved {
            size = CGSize(width: min(saved.width, visible.width), height: min(saved.height, visible.height))
        } else {
            size = CGSize(width: fit(ideal.width, share: visible.width * 0.9, floor: minimum.width, room: visible.width),
                          height: fit(ideal.height, share: visible.height * 0.8, floor: minimum.height, room: visible.height))
        }
        guard let saved else {
            return CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                          width: size.width, height: size.height).integral
        }
        // Keep its place as far as the screen allows.
        let x = min(max(saved.minX, visible.minX), visible.maxX - size.width)
        let y = min(max(saved.minY, visible.minY), visible.maxY - size.height)
        return CGRect(x: x, y: y, width: size.width, height: size.height).integral
    }

    /// The ideal, cut to its share of the screen but not below the floor, and never past the room.
    private static func fit(_ ideal: CGFloat, share: CGFloat, floor: CGFloat, room: CGFloat) -> CGFloat {
        min(max(min(ideal, share), floor), room)
    }
}
