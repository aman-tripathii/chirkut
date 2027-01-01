// Adapted from code-savan/veylit @ 2.6.0, src/StillSpace.swift, licence MIT.
import AppKit

/// Keeps the island still while desktops slide past.
///
/// Since macOS 27.2 a `.stationary` window is carried along with its desktop during a swipe. A window
/// in a SkyLight space of its own belongs to no desktop, so it stays where it is, under the camera.
/// The calls are private and looked up while running: where one is missing or refuses, `init` or
/// `hold` says so and the island rides on the desktops as before (CLAUDE.md rule 8).
/// Checked on 27.3 (2027-01-01) with a two-point test window: it left every desktop, stayed on screen,
/// and stayed held after a resize and after being ordered out and in.
@MainActor
final class StillSpace {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Create = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias Level = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias Show = @convention(c) (Int32, CFArray) -> Void
    private typealias Move = @convention(c) (Int32, Int32, CFArray, Int32) -> Void
    private typealias Where = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?

    /// Every kind of desktop: the user's, full-screen ones and the rest.
    private static let allSpaces: Int32 = 7
    private let connection: Int32
    private let space: Int32
    private let show: Show
    private let move: Move
    private let spacesOf: Where

    init?() {
        guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_NOW | RTLD_LOCAL),
              let connect = dlsym(library, "SLSMainConnectionID"), let create = dlsym(library, "SLSSpaceCreate"),
              let level = dlsym(library, "SLSSpaceSetAbsoluteLevel"), let show = dlsym(library, "SLSShowSpaces"),
              let move = dlsym(library, "SLSSpaceAddWindowsAndRemoveFromSpaces"), let spacesOf = dlsym(library, "SLSCopySpacesForWindows") else { return nil }
        connection = unsafeBitCast(connect, to: Connection.self)()
        space = unsafeBitCast(create, to: Create.self)(connection, 1, 0)
        self.show = unsafeBitCast(show, to: Show.self)
        self.move = unsafeBitCast(move, to: Move.self)
        self.spacesOf = unsafeBitCast(spacesOf, to: Where.self)
        // Level 0, like the desktops, so menus and dragged files still go over the island.
        guard space > 0, unsafeBitCast(level, to: Level.self)(connection, space, 0) == 0 else { return nil }
    }

    /// In no ordinary desktop, so in the still one.
    func holds(_ window: NSWindow) -> Bool {
        StillSpace.isHeld(desktops: spacesOf(connection, Self.allSpaces, [window.windowNumber] as CFArray)?.takeRetainedValue() as? [Int])
    }

    /// Held when macOS lists no desktop for the window; an answer that cannot be read counts as held too,
    /// as in the original, so the window is never moved twice.
    nonisolated static func isHeld(desktops: [Int]?) -> Bool { (desktops ?? []).isEmpty }

    /// Call it with the window on screen: a window that is not showing has no place to keep.
    @discardableResult
    func hold(_ window: NSWindow) -> Bool {
        guard window.isVisible else { return false }
        if holds(window) { return true }
        show(connection, [space] as CFArray)
        move(connection, space, [window.windowNumber] as CFArray, Self.allSpaces)
        return holds(window)
    }
}
