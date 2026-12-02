import AppKit
import CoreGraphics

/// Whether the front app covers the island's screen in fullscreen. Uses only window bounds and
/// owners from the window list, which need no Accessibility or Screen Recording permission.
/// (Atoll f32ad2b also confirms with AXFullScreen; Chirkut has no Accessibility access.)
public enum FullscreenDetector {
    struct Window: Equatable {
        let ownerPID: pid_t
        let layer: Int
        let bounds: CGRect
    }

    /// A normal-layer window of the front app exactly covering the screen.
    static func isFullscreen(windows: [Window], frontPID: pid_t, screenBounds: CGRect) -> Bool {
        windows.contains { window in
            window.ownerPID == frontPID && window.layer == 0
                && abs(window.bounds.width - screenBounds.width) < 1
                && abs(window.bounds.height - screenBounds.height) < 1
                && abs(window.bounds.minX - screenBounds.minX) < 1
                && abs(window.bounds.minY - screenBounds.minY) < 1
        }
    }

    @MainActor
    public static func frontAppIsFullscreen(on screen: NSScreen) -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]]
        else { return false }
        let screenBounds = CGDisplayBounds(CGDirectDisplayID(number.uint32Value))
        let windows = list.compactMap { info -> Window? in
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  let boundsInfo = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsInfo)
            else { return nil }
            return Window(ownerPID: pid, layer: layer, bounds: bounds)
        }
        return isFullscreen(windows: windows, frontPID: front.processIdentifier, screenBounds: screenBounds)
    }
}
