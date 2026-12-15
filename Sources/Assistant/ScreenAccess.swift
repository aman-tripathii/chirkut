import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit

/// Screen Recording, which Chirkut's eyes need (ScreenFeed, ScreenStream), and noticing when it goes away.
///
/// macOS can take it back: since Sequoia it asks again about once a month for apps that capture the screen, and
/// updates have reset it. So Chirkut remembers that it was allowed, and notes when a capture is refused while
/// the switch still reads as on (the monthly prompt is waiting), to say what happened instead of "not allowed".
public enum ScreenAccess {
    public enum State: Equatable, Sendable {
        /// Allowed, and captures work.
        case allowed
        /// Never allowed.
        case off
        /// Allowed before, off now: switched off, or reset by macOS.
        case lost
        /// The switch reads as on, but macOS refused a capture in the last hour: it is probably asking again.
        case refused
    }

    static let wasAllowedKey = "screenAccess.wasAllowed"
    static let refusedAtKey = "screenAccess.refusedAt"
    /// How long a refused capture keeps the state at `refused` without a working capture since.
    static let refusedFor: TimeInterval = 3600

    public static var isGranted: Bool { CGPreflightScreenCaptureAccess() }

    /// The state now, and remembers "was allowed" for later.
    public static func check(now: Date = .now) -> State {
        let granted = isGranted
        if granted { UserDefaults.standard.set(true, forKey: wasAllowedKey) }
        return state(granted: granted, wasAllowed: UserDefaults.standard.bool(forKey: wasAllowedKey),
                     refusedAt: UserDefaults.standard.object(forKey: refusedAtKey) as? Date, now: now)
    }

    static func state(granted: Bool, wasAllowed: Bool, refusedAt: Date?, now: Date) -> State {
        if granted {
            if let refusedAt, now.timeIntervalSince(refusedAt) < refusedFor { return .refused }
            return .allowed
        }
        return wasAllowed ? .lost : .off
    }

    /// A capture failed because macOS said no.
    public static func noteRefused(at time: Date = .now) { UserDefaults.standard.set(time, forKey: refusedAtKey) }
    /// A capture worked: any earlier refusal is over.
    public static func noteCaptured() { UserDefaults.standard.removeObject(forKey: refusedAtKey) }

    /// Whether an error from ScreenCaptureKit is macOS refusing (rather than a window that went away).
    public static func isRefusal(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == SCStreamErrorDomain && error.code == SCStreamError.Code.userDeclined.rawValue
    }

    /// Adds Chirkut to the list (an app that never asks is not listed) and opens the page.
    @MainActor public static func request() {
        CGRequestScreenCaptureAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") { NSWorkspace.shared.open(url) }
    }

    /// One sentence for the user (and the model) about the state, nil when all is well.
    public static func problem(_ state: State) -> String? {
        switch state {
        case .allowed: nil
        case .off: "Chirkut needs Screen Recording to read the screen: System Settings, Privacy & Security, Screen & System Audio Recording, turn on Chirkut. macOS may ask to quit and reopen it."
        case .lost: "Screen Recording was allowed before and is off now (macOS resets it at times). Turn Chirkut back on in System Settings, Privacy & Security, Screen & System Audio Recording."
        case .refused: "macOS stopped the screen capture. It is probably asking whether Chirkut may keep recording the screen: look for its prompt and choose Allow."
        }
    }
}
