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
    public internal(set) var items: [IslandItem] = []

    public init() {}
}

/// Owns the island window: places it on the right screen, resizes it when it opens and closes,
/// and follows display changes.
@MainActor
public final class NotchController {
    /// Width of each compact slot beside the cutout.
    public static let sideSlotWidth: CGFloat = 34
    static let expandedWidth: CGFloat = 520
    static let rowHeight: CGFloat = 40
    static let maxVisibleRows = 5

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
        applyFrame()
    }

    /// Replaces what the island shows. The resting island grows its side slots when there is
    /// something to show and shrinks back to the bare cutout when there is not.
    public func setItems(_ items: [IslandItem]) {
        guard items != state.items else { return }
        state.items = items
        applyFrame()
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
        applyFrame()
    }

    /// The open island's size: one row per item (capped), or one row for the empty message.
    static func expandedSize(itemCount: Int, restingHeight: CGFloat) -> CGSize {
        let rows = CGFloat(min(max(itemCount, 1), maxVisibleRows))
        return CGSize(width: expandedWidth, height: restingHeight + 14 + rows * rowHeight + 14)
    }

    private func currentFrame() -> CGRect? {
        guard let geometry = state.geometry else { return nil }
        switch state.mode {
        case .resting:
            return state.items.isEmpty
                ? geometry.restingFrame
                : geometry.compactFrame(sideWidth: Self.sideSlotWidth)
        case .expanded:
            let size = Self.expandedSize(
                itemCount: state.items.count, restingHeight: geometry.restingFrame.height
            )
            return geometry.expandedFrame(size: size)
        }
    }

    private func applyFrame() {
        guard let panel, let frame = currentFrame() else { return }
        // The SwiftUI shape animates; the window snaps. Revisit if edges flicker.
        panel.setFrame(frame, display: true, animate: false)
    }
}
