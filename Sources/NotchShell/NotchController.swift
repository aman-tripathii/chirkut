import AppKit
import Observation
import SwiftUI

/// What the island is doing right now.
@MainActor
@Observable
public final class NotchState {
    public enum Mode: Equatable, Sendable {
        case resting
        case expanded
    }

    public internal(set) var mode: Mode = .resting
    public internal(set) var geometry: NotchGeometry?

    public init() {}
}

/// Owns the island window: places it on the right screen, resizes it when it opens and closes,
/// and follows display changes.
@MainActor
public final class NotchController {
    /// The size of the island when open. Content-driven sizing replaces this in phase 1.
    public static let expandedSize = CGSize(width: 520, height: 180)

    public let state = NotchState()
    private var panel: NotchPanel?
    private var screenObserver: NSObjectProtocol?

    public init() {}

    public func start() {
        layout()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.layout() }
        }
    }

    public func stop() {
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        panel?.orderOut(nil)
        panel = nil
    }

    public func setMode(_ mode: NotchState.Mode) {
        guard mode != state.mode else { return }
        state.mode = mode
        applyFrame(animated: true)
    }

    private func layout() {
        guard let screen = NSScreen.islandScreen else { return }
        state.geometry = screen.notchGeometry

        if panel == nil {
            let panel = NotchPanel(contentRect: currentFrame() ?? .zero)
            let root = NotchView(state: state) { [weak self] hovering in
                self?.setMode(hovering ? .expanded : .resting)
            }
            panel.contentView = NSHostingView(rootView: root)
            panel.orderFrontRegardless()
            self.panel = panel
        }
        applyFrame(animated: false)
    }

    private func currentFrame() -> CGRect? {
        guard let geometry = state.geometry else { return nil }
        switch state.mode {
        case .resting: return geometry.restingFrame
        case .expanded: return geometry.expandedFrame(size: Self.expandedSize)
        }
    }

    private func applyFrame(animated: Bool) {
        guard let panel, let frame = currentFrame() else { return }
        panel.setFrame(frame, display: true, animate: false)
        _ = animated // The SwiftUI shape animates; the window snaps. Revisit if edges flicker.
    }
}
