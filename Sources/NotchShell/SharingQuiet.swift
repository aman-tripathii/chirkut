import CoreGraphics
import Foundation

/// Quiet for as long as others can see the screen. Pure logic; `ScreenWatch` says whether they can.
public struct SharingQuiet: Equatable, Sendable {
    /// Sharing counts as over only after this long: switching to another window in a call stops the picture for a
    /// moment, and a message must not slip through then.
    public static let grace: TimeInterval = 5

    public var enabled: Bool
    private var lastSeen: Date?
    private var ended = false

    public init(enabled: Bool = true) { self.enabled = enabled }

    public mutating func update(watched: Bool, at now: Date) {
        if watched {
            lastSeen = now
        } else if let seen = lastSeen, now.timeIntervalSince(seen) > Self.grace {
            lastSeen = nil
            ended = false
        }
    }

    public var isQuiet: Bool { enabled && lastSeen != nil && !ended }

    /// The user wants sound and banners back although the screen is shared. Holds until this sharing is over.
    public mutating func end() { if lastSeen != nil { ended = true } }
}

/// Whether something is showing or recording this screen now.
public enum ScreenWatch {
    private typealias Present = @convention(c) () -> Bool

    /// WindowServer's own answer, true while any app streams a display or a window: calls in a browser, Zoom, a screen
    /// recorder. A private call, looked up while running, so a macOS without it only loses this part. Checked on 27.3
    /// (2026-12-29): on within 0.1 seconds for a display and for a single window, off right after, and never on
    /// for a single picture like the ones look_at_window takes. The call was found in Veylit (MIT).
    private static let present: Present? = {
        guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_LAZY),
              let symbol = dlsym(library, "SLSIsScreenWatcherPresent") else { return nil }
        return unsafeBitCast(symbol, to: Present.self)
    }()

    public static var seesSharing: Bool { present != nil }

    public static var isWatched: Bool { present?() == true || isMirrored }

    /// The same picture on two displays, as with a projector.
    private static var isMirrored: Bool {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success, count > 1 else { return false }
        return ids.prefix(Int(count)).contains { CGDisplayIsInMirrorSet($0) != 0 }
    }
}
