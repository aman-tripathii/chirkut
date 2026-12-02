import AppKit

extension NSScreen {
    /// Whether this screen has a camera cutout.
    public var hasHardwareNotch: Bool {
        notchGeometry.kind == .hardwareNotch
    }

    /// The island geometry for this screen.
    public var notchGeometry: NotchGeometry {
        NotchGeometry.resolve(
            screenFrame: frame,
            safeAreaTop: safeAreaInsets.top,
            auxiliaryLeftWidth: auxiliaryTopLeftArea?.width,
            auxiliaryRightWidth: auxiliaryTopRightArea?.width
        )
    }

    /// The screen the island lives on: the built-in notched display when there is one, otherwise
    /// the main screen. A display picker in Settings replaces this rule later.
    @MainActor
    public static var islandScreen: NSScreen? {
        screens.first(where: \.hasHardwareNotch) ?? main ?? screens.first
    }
}
