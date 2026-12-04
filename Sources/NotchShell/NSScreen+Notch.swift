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

    /// The screen the island lives on (Settings › Appearance › Display): the built-in notched
    /// display when there is one, otherwise the one with the menu bar; or always the menu bar's.
    @MainActor
    public static var islandScreen: NSScreen? {
        switch IslandStyle.current.display {
        case .automatic: screens.first(where: \.hasHardwareNotch) ?? screens.first ?? main
        case .menuBar: screens.first ?? main
        }
    }
}
