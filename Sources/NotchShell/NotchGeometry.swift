import CoreGraphics

/// Where the island sits on one screen.
///
/// Pure value logic with no AppKit, so it is unit-testable. `NSScreen+Notch.swift` feeds it the
/// real screen numbers.
///
/// Coordinates are AppKit screen coordinates: origin bottom-left, y grows upward.
public struct NotchGeometry: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// A MacBook display with a camera cutout. The island wraps the cutout.
        case hardwareNotch
        /// An external display or a Mac without a notch. The island floats as a pill.
        case floatingPill
    }

    public let kind: Kind
    /// The island at rest: the cutout itself, or the pill.
    public let restingFrame: CGRect

    /// The pill drawn on screens without a notch.
    public static let pillSize = CGSize(width: 190, height: 32)

    public init(kind: Kind, restingFrame: CGRect) {
        self.kind = kind
        self.restingFrame = restingFrame
    }

    /// Resolves the island for one screen.
    ///
    /// A screen has a hardware notch only when it reports a top safe-area inset AND both auxiliary
    /// top areas (the strips of menu bar either side of the cutout). The cutout width is whatever
    /// the two strips leave between them.
    ///
    /// - Parameters:
    ///   - screenFrame: `NSScreen.frame`.
    ///   - safeAreaTop: `NSScreen.safeAreaInsets.top`. Zero on screens without a notch.
    ///   - auxiliaryLeftWidth: width of `NSScreen.auxiliaryTopLeftArea`, nil without a notch.
    ///   - auxiliaryRightWidth: width of `NSScreen.auxiliaryTopRightArea`, nil without a notch.
    public static func resolve(
        screenFrame: CGRect,
        safeAreaTop: CGFloat,
        auxiliaryLeftWidth: CGFloat?,
        auxiliaryRightWidth: CGFloat?
    ) -> NotchGeometry {
        if safeAreaTop > 0, let left = auxiliaryLeftWidth, let right = auxiliaryRightWidth {
            let width = screenFrame.width - left - right
            if width > 0 {
                let frame = CGRect(
                    x: screenFrame.minX + left,
                    y: screenFrame.maxY - safeAreaTop,
                    width: width,
                    height: safeAreaTop
                )
                return NotchGeometry(kind: .hardwareNotch, restingFrame: frame)
            }
        }

        let size = pillSize
        let frame = CGRect(
            x: screenFrame.midX - size.width / 2,
            y: screenFrame.maxY - size.height,
            width: size.width,
            height: size.height
        )
        return NotchGeometry(kind: .floatingPill, restingFrame: frame)
    }

    /// The island at rest with a slot of `sideWidth` on each side of the cutout, for the status dot
    /// and the count. Same height, still centred and pinned to the top.
    public func compactFrame(sideWidth: CGFloat) -> CGRect {
        restingFrame.insetBy(dx: -max(0, sideWidth), dy: 0)
    }

    /// The frame for the island opened to `size`: centred on the resting island, top edge pinned
    /// to the top of the screen, and never narrower or shorter than the island at rest.
    public func expandedFrame(size: CGSize) -> CGRect {
        let width = max(size.width, restingFrame.width)
        let height = max(size.height, restingFrame.height)
        return CGRect(
            x: restingFrame.midX - width / 2,
            y: restingFrame.maxY - height,
            width: width,
            height: height
        )
    }
}
