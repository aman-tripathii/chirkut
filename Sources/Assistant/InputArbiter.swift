import AppKit
import CoreGraphics
import Foundation

/// Who has the mouse and keyboard. Chirkut's own input carries its tag (TaggedEventPoster); anything else is the
/// person at the Mac, and they come first: once they touch anything while Chirkut is acting, Chirkut posts
/// nothing more for that request (freefall's yield rule; written fresh here).
///
/// It listens through NSEvent's global monitor, which needs only Accessibility (already granted for the UI
/// tools), cannot be switched off by a slow callback the way an event tap can, and sees the CGEvent underneath,
/// tag included. Chirkut's own windows are not seen by a global monitor: typing into Chirkut never counts.
@MainActor
public final class InputArbiter {
    public static let shared = InputArbiter()

    /// Bumped on every human input: a request that started before it may not post again.
    public private(set) var generation = 0
    /// System uptime of the last human input.
    public private(set) var lastHuman: TimeInterval?
    /// Called on human input while Chirkut is acting (once per request).
    public var onYield: ((String) -> Void)?

    /// A pointer move this far or less is a hand resting on the mouse, not taking over.
    nonisolated static let moveSlack: CGFloat = 3

    private var monitor: Any?
    private var lastPointer: CGPoint?
    /// The request Chirkut is serving, as the generation it started in, and whether it has posted input yet.
    private var request: (generation: Int, acting: Bool)?

    public init() {}

    public func start() {
        guard monitor == nil else { return }
        let kinds: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged,
                                             .rightMouseDragged, .scrollWheel, .keyDown, .flagsChanged]
        monitor = NSEvent.addGlobalMonitorForEvents(matching: kinds) { [weak self] event in
            MainActor.assumeIsolated { self?.heard(event) }
        }
    }

    public func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    func heard(_ event: NSEvent) {
        guard let cg = event.cgEvent else { return }
        if TaggedEventPoster.isChirkut(cg) { lastPointer = cg.location; return }
        let human = Self.isHuman(type: event.type, at: cg.location, previous: lastPointer)
        lastPointer = cg.location
        if human { humanInput() }
    }

    /// Pure, for tests: is this untagged event the person taking over?
    nonisolated static func isHuman(type: NSEvent.EventType, at point: CGPoint, previous: CGPoint?) -> Bool {
        guard type == .mouseMoved else { return true }
        guard let previous else { return false }
        return hypot(point.x - previous.x, point.y - previous.y) > moveSlack
    }

    func humanInput(at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        generation += 1
        lastHuman = time
        if let request, request.acting, request.generation == generation - 1 {
            onYield?("You took the mouse or keyboard, so Chirkut stopped acting.")
        }
    }

    /// A new request starts: earlier human input does not hold it back.
    public func beginRequest() { request = (generation, false) }

    /// Input this recent means the person is busy with the mouse or keyboard: Chirkut does not start acting.
    nonisolated static let busyFor: TimeInterval = 0.5

    /// May Chirkut post input now? Before its first action, only input in the last half second holds it back
    /// (moving the mouse while it thinks is fine); after that, any input since it began acting stops it.
    public func mayPost(at time: TimeInterval = ProcessInfo.processInfo.systemUptime) throws {
        guard let current = request else { return }   // outside a request (a rehearsal, a test): nothing to yield to
        if !current.acting {
            if let lastHuman, time - lastHuman < Self.busyFor {
                throw ToolFailure("The user is using the mouse or keyboard right now, so Chirkut did not act. Ask them to let go, or wait.")
            }
            request = (generation, true)
            return
        }
        guard current.generation == generation else {
            throw ToolFailure("The user took over the mouse or keyboard, so Chirkut stopped. Say what you did so far and ask before going on.")
        }
    }

    public func endRequest() { request = nil }

    /// The person pressed Allow: that is permission to go on, though reaching the card took the mouse. Input before
    /// now no longer counts; input after it still stops Chirkut. (An allowed Submit was refused as "the user took
    /// over", 2026-12-16: moving to the card had counted.)
    public func allowed() {
        guard let current = request else { return }
        request = (generation, current.acting)
        lastHuman = nil
    }
}

/// A poster that asks the arbiter first: the one Chirkut's tools use.
@MainActor
public final class ArbitratedPoster: InputPoster {
    let inner: InputPoster
    let arbiter: InputArbiter
    public init(_ inner: InputPoster = TaggedEventPoster(), arbiter: InputArbiter = .shared) { self.inner = inner; self.arbiter = arbiter }

    public func post(_ action: InputAction, to target: InputTarget) throws -> TimeInterval {
        try arbiter.mayPost()
        return try inner.post(action, to: target)
    }
}
