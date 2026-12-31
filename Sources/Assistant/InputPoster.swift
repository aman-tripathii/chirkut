import CoreGraphics
import Foundation

/// One synthetic input: what Chirkut's hands can do. Points are global display coordinates, top-left origin,
/// the space CGEvent and the Accessibility tree share.
public enum InputAction: Sendable, Equatable {
    case click(CGPoint, count: Int = 1)
    case rightClick(CGPoint)
    case key(CGKeyCode, flags: CGEventFlags = [])
    /// Text typed as Unicode key events, in chunks the system accepts (see Typing.chunks).
    case text(String)
    /// The pointer moves there (hover), no button.
    case move(CGPoint)
    /// The pieces of a drag, posted with pauses between them by Pointer.drag: apps ignore a drag sent all at once.
    case press(CGPoint)
    case dragTo(CGPoint)
    case release(CGPoint)

    public var name: String {
        switch self {
        case .click(_, let count): count == 2 ? "double-click" : "click"
        case .rightClick: "right-click"
        case .key: "key"
        case .text: "text"
        case .move: "move"
        case .press, .dragTo, .release: "drag"
        }
    }
}

/// Where an action goes: the whole session (moves the real pointer), or one app's process (no pointer move).
public enum InputTarget: Sendable, Equatable {
    case session
    case process(pid_t)
}

/// The only way Chirkut posts synthetic input. A recording poster stands in for tests and rehearsals, so an
/// acting test can run without touching the Mac (freefall's dry-run poster; written fresh here).
@MainActor
public protocol InputPoster: AnyObject {
    /// Posts the action; returns the system uptime (seconds) just before the first event went out.
    @discardableResult
    func post(_ action: InputAction, to target: InputTarget) throws -> TimeInterval
}

/// Records what would have been posted, and posts nothing.
@MainActor
public final class RecordingPoster: InputPoster {
    public private(set) var posted: [(action: InputAction, target: InputTarget)] = []
    public init() {}
    public func post(_ action: InputAction, to target: InputTarget) throws -> TimeInterval {
        posted.append((action, target))
        return ProcessInfo.processInfo.systemUptime
    }
}

/// Real events, every one tagged as Chirkut's in `eventSourceUserData`. Anything without the tag is the
/// person at the Mac: Phase 2's listen-only tap uses that to stop the agent the moment they move.
@MainActor
public final class TaggedEventPoster: InputPoster {
    /// "CHIRKUT!" as eight bytes. Any value works as long as nothing else uses it.
    public nonisolated static let tag: Int64 = 0x4348_4952_4B55_5421

    public nonisolated static func isChirkut(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == tag
    }

    /// Tells the app's own events apart: one private source for all of them.
    private let source: CGEventSource?

    public init() {
        source = CGEventSource(stateID: .privateState)
        source?.userData = Self.tag
    }

    public func events(for action: InputAction) throws -> [CGEvent] {
        func mouse(_ type: CGEventType, _ point: CGPoint, _ button: CGMouseButton, clicks: Int) throws -> CGEvent {
            guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button) else {
                throw ToolFailure("Could not make the pointer event.")
            }
            event.setIntegerValueField(.mouseEventClickState, value: Int64(clicks))
            event.flags = []   // as for text below: a click that inherits ⌘ or ⌥ is a different click
            return event
        }
        switch action {
        case .click(let point, let count):
            // A double click is two pairs, the second with click state 2.
            return try (1...max(1, count)).flatMap { n in
                [try mouse(.leftMouseDown, point, .left, clicks: n), try mouse(.leftMouseUp, point, .left, clicks: n)]
            }
        case .rightClick(let point):
            return [try mouse(.rightMouseDown, point, .right, clicks: 1), try mouse(.rightMouseUp, point, .right, clicks: 1)]
        case .key(let code, let flags):
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) else {
                throw ToolFailure("Could not make the key press.")
            }
            down.flags = flags
            up.flags = flags
            return [down, up]
        case .move(let point):
            return [try mouse(.mouseMoved, point, .left, clicks: 0)]
        case .press(let point):
            return [try mouse(.leftMouseDown, point, .left, clicks: 1)]
        case .dragTo(let point):
            return [try mouse(.leftMouseDragged, point, .left, clicks: 1)]
        case .release(let point):
            return [try mouse(.leftMouseUp, point, .left, clicks: 1)]
        case .text(let text):
            return try Typing.chunks(text).flatMap { chunk -> [CGEvent] in
                guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                      let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else { throw ToolFailure("Could not make the typing events.") }
                let units = Array(chunk.utf16)
                down.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                up.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                // Said outright: a new event takes the modifiers its source last sent, so text typed after a ⌘A
                // arrived as ⌘ + text, and the app took it for a shortcut and dropped it (2026-12-31).
                down.flags = []
                up.flags = []
                return [down, up]
            }
        }
    }

    public func post(_ action: InputAction, to target: InputTarget) throws -> TimeInterval {
        let events = try events(for: action)
        let sent = ProcessInfo.processInfo.systemUptime
        for event in events {
            switch target {
            case .session: event.post(tap: .cgSessionEventTap)
            case .process(let pid): event.postToPid(pid)
            }
        }
        return sent
    }
}
