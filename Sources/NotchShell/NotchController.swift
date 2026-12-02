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
    /// Picked options per prompt id: one index list per choice group. Lives here, not in view
    /// state, because the Command Line Tools cannot expand SwiftUI's `@State` macro.
    public internal(set) var selections: [String: [[Int]]] = [:]
    /// Meters shown across the top of the open island (plan usage).
    public internal(set) var gauges: [IslandGauge] = []
    /// What is playing, if anything.
    public internal(set) var media: IslandMedia?
    /// The row under the pointer, for its hover highlight.
    public internal(set) var hoveredItemID: String?
    /// Prompts whose long body the user opened in full.
    public internal(set) var shownInFull: Set<String> = []

    func isShownInFull(_ prompt: IslandPrompt) -> Bool { shownInFull.contains(prompt.id) }

    public init() {}

    func selection(for prompt: IslandPrompt) -> [[Int]] {
        selections[prompt.id] ?? Array(repeating: [], count: prompt.choices.count)
    }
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
    static let gaugeRowHeight: CGFloat = 26
    static let mediaRowHeight: CGFloat = 46

    public let state = NotchState()
    /// Called with (prompt id, action id, selections) when the user acts on a prompt.
    public var onPromptAction: ((String, String, [[Int]]) -> Void)?
    /// Called with an item id when the user clicks its row.
    public var onItemTap: ((String) -> Void)?
    /// Called with an item id when the user presses its reply button.
    public var onItemReply: ((String) -> Void)?
    /// Called when the user presses a media button.
    public var onMediaAction: ((IslandMedia.Action) -> Void)?

    private var panel: NotchPanel?
    private var screenObserver: NSObjectProtocol?
    private var isHovering = false
    private var peekUntil: Date?
    private var peekTask: Task<Void, Never>?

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

    /// Replaces what is playing. At rest, media shows beside the cutout only when no agent does.
    public func setMedia(_ media: IslandMedia?) {
        guard media != state.media else { return }
        state.media = media
        applyFrame()
    }

    /// Replaces the meters across the top of the open island.
    public func setGauges(_ gauges: [IslandGauge]) {
        guard gauges != state.gauges else { return }
        state.gauges = gauges
        applyFrame()
    }

    /// How long a new prompt holds the island open before it folds back to the notch. The prompt
    /// stays reachable on hover; the island never blocks the screen until answered.
    public static let promptPeek: Duration = .seconds(8)

    /// Replaces the open questions. A new prompt opens the island briefly (see `promptPeek`).
    public func setPrompts(_ prompts: [IslandPrompt]) {
        guard prompts != state.prompts else { return }
        let known = Set(state.prompts.map(\.id))
        let arrived = prompts.contains { !known.contains($0.id) }
        state.prompts = prompts
        if arrived { peek(for: Self.promptPeek) }
        let live = Set(prompts.map(\.id))
        state.selections = state.selections.filter { live.contains($0.key) }
        state.shownInFull = state.shownInFull.intersection(live)
        refreshMode()
    }

    // MARK: - User input

    func pick(promptID: String, group: Int, option: Int) {
        guard let prompt = state.prompts.first(where: { $0.id == promptID }) else { return }
        let updated = prompt.toggling(state.selection(for: prompt), group: group, option: option)
        state.selections[promptID] = updated
        if let action = prompt.actionOnPick, prompt.isComplete(updated) {
            onPromptAction?(promptID, action, updated)
        }
    }

    func showInFull(promptID: String) {
        state.shownInFull.insert(promptID)
        applyFrame()
    }

    func act(promptID: String, actionID: String) {
        guard let prompt = state.prompts.first(where: { $0.id == promptID }) else { return }
        onPromptAction?(promptID, actionID, state.selection(for: prompt))
    }

    /// Opens the island briefly (for example when a session finishes), then lets it rest again.
    /// A newer peek extends the current one.
    public func peek(for duration: Duration = .seconds(3)) {
        let seconds = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        peekUntil = Date().addingTimeInterval(seconds)
        refreshMode()
        peekTask?.cancel()
        peekTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.peekUntil = nil
            self?.refreshMode()
        }
    }

    private func setHovering(_ hovering: Bool) {
        isHovering = hovering
        refreshMode()
    }

    /// Open while hovered or peeking; resting otherwise. A waiting prompt does not hold it open.
    private func refreshMode() {
        let peeking = peekUntil.map { $0 > Date() } ?? false
        state.mode = (isHovering || peeking) ? .expanded : .resting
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
                onAction: { [weak self] promptID, actionID in self?.act(promptID: promptID, actionID: actionID) },
                onShowInFull: { [weak self] promptID in self?.showInFull(promptID: promptID) },
                onPick: { [weak self] promptID, group, option in
                    self?.pick(promptID: promptID, group: group, option: option)
                },
                onItemTap: { [weak self] itemID in self?.onItemTap?(itemID) },
                onItemReply: { [weak self] itemID in self?.onItemReply?(itemID) },
                onItemHover: { [weak self] itemID, hovering in
                    guard let self else { return }
                    if hovering { self.state.hoveredItemID = itemID }
                    else if self.state.hoveredItemID == itemID { self.state.hoveredItemID = nil }
                },
                onMediaAction: { [weak self] action in self?.onMediaAction?(action) }
            )
            panel.contentView = NSHostingView(rootView: root)
            panel.orderFrontRegardless()
            self.panel = panel
        }
        applyFrame()
    }

    /// The open island's size: a prompt card of `promptHeight` (if any) plus item rows, or the
    /// item rows alone (one row for the empty message).
    static func expandedSize(
        itemCount: Int, promptHeight: CGFloat? = nil, hasGauges: Bool = false, hasMedia: Bool = false,
        restingHeight: CGFloat
    ) -> CGSize {
        var height: CGFloat
        if let promptHeight {
            let rows = CGFloat(min(itemCount, maxRowsBesidePrompt))
            height = restingHeight + 14 + promptHeight + rows * rowHeight + 14
        } else {
            let rows = CGFloat(min(max(itemCount, 1), maxVisibleRows))
            height = restingHeight + 14 + rows * rowHeight + 14
        }
        if hasGauges { height += gaugeRowHeight }
        if hasMedia {
            height += mediaRowHeight
            // With media but no agents, drop the "No agents running." row.
            if itemCount == 0 && promptHeight == nil { height -= rowHeight }
        }
        return CGSize(width: expandedWidth, height: height)
    }

    private func currentFrame() -> CGRect? {
        guard let geometry = state.geometry else { return nil }
        switch state.mode {
        case .resting:
            return state.items.isEmpty && state.media == nil
                ? geometry.restingFrame
                : geometry.compactFrame(sideWidth: Self.sideSlotWidth)
        case .expanded:
            let size = Self.expandedSize(
                itemCount: state.items.count,
                promptHeight: state.prompts.first.map { $0.height(shownInFull: state.isShownInFull($0)) },
                hasGauges: !state.gauges.isEmpty,
                hasMedia: state.media != nil,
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
