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
    /// Questions waiting for the user. While any exist the island stays open.
    public internal(set) var prompts: [IslandPrompt] = []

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
    static let maxRowsBesidePrompt = 2
    static let promptHeight: CGFloat = 178

    public let state = NotchState()
    /// Called with (prompt id, action id) when the user clicks a prompt button.
    public var onPromptAction: ((String, String) -> Void)?

    private var panel: NotchPanel?
    private var screenObserver: NSObjectProtocol?
    private var isHovering = false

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

    /// Replaces what the island shows. The resting island grows its side slots when there is
    /// something to show and shrinks back to the bare cutout when there is not.
    public func setItems(_ items: [IslandItem]) {
        guard items != state.items else { return }
        state.items = items
        refreshMode()
    }

    /// Replaces the open questions. A prompt opens the island and keeps it open until answered.
    public func setPrompts(_ prompts: [IslandPrompt]) {
        guard prompts != state.prompts else { return }
        state.prompts = prompts
        refreshMode()
    }

    private func setHovering(_ hovering: Bool) {
        isHovering = hovering
        refreshMode()
    }

    /// Open while hovered or while a prompt waits; resting otherwise.
    private func refreshMode() {
        state.mode = (isHovering || !state.prompts.isEmpty) ? .expanded : .resting
        applyFrame()
    }

    private func layout() {
        guard let screen = NSScreen.islandScreen else { return }
        state.geometry = screen.notchGeometry

        if panel == nil {
            let panel = NotchPanel(contentRect: currentFrame() ?? .zero)
            let root = NotchView(
                state: state,
                onHover: { [weak self] hovering in self?.setHovering(hovering) },
                onAction: { [weak self] promptID, actionID in self?.onPromptAction?(promptID, actionID) }
            )
            panel.contentView = NSHostingView(rootView: root)
            panel.orderFrontRegardless()
            self.panel = panel
        }
        applyFrame()
    }

    /// The open island's size: a prompt card (if any) plus item rows, or the empty message.
    static func expandedSize(itemCount: Int, promptCount: Int = 0, restingHeight: CGFloat) -> CGSize {
        let height: CGFloat
        if promptCount > 0 {
            let rows = CGFloat(min(itemCount, maxRowsBesidePrompt))
            height = restingHeight + 14 + promptHeight + rows * rowHeight + 14
        } else {
            let rows = CGFloat(min(max(itemCount, 1), maxVisibleRows))
            height = restingHeight + 14 + rows * rowHeight + 14
        }
        return CGSize(width: expandedWidth, height: height)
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
                itemCount: state.items.count,
                promptCount: state.prompts.count,
                restingHeight: geometry.restingFrame.height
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
