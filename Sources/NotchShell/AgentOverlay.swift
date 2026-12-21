import AppKit
import SwiftUI

/// Where Chirkut is about to act, drawn over the screen for a moment before it acts: an outline around the target
/// and a small label above it with Stop. Two small panels, never one over the whole screen: the outline lets every
/// click through, and only the label takes the pointer (for Stop). Neither ever activates Chirkut.
/// Colours follow docs/DESIGN.md: white on the island's black, no accent colour.
@MainActor
public final class AgentOverlay {
    private var outline: NSPanel?
    private var label: NSPanel?
    private var hideTask: Task<Void, Never>?

    public init() {}

    /// Where the Stop button is now (global top-left points), for a test that presses it.
    public var stopButton: CGRect? {
        guard let label, label.isVisible else { return nil }
        let frame = label.frame, top = NSScreen.screens.first?.frame.maxY ?? 0
        // Stop sits at the label's right end: its last 60 points.
        return CGRect(x: frame.maxX - 60, y: top - frame.maxY, width: 56, height: frame.height)
    }

    /// The label with Stop (AppKit screen points) while it shows, for whatever must not cover it.
    public var labelFrame: CGRect? { label?.isVisible == true ? label?.frame : nil }

    /// Shows the outline around `target` (global top-left points, as Accessibility and CGEvent use) and the label
    /// above it. `onStop` runs when Stop is pressed.
    /// `labelOnLeft`: the label ends at the target's right edge instead of starting at its left one, leaving its right
    /// side free (the character points from there).
    public func show(target: CGRect, label text: String, labelOnLeft: Bool = false, onStop: @escaping () -> Void) {
        hideTask?.cancel()
        let frame = Self.appKit(target).insetBy(dx: -6, dy: -6)
        let outline = self.outline ?? Self.panel(clickable: false)
        outline.setFrame(frame, display: false)
        outline.contentView = NSHostingView(rootView: OutlineView())
        outline.alphaValue = 1
        outline.orderFrontRegardless()
        self.outline = outline

        let pill = self.label ?? Self.panel(clickable: true)
        let host = NSHostingView(rootView: LabelView(text: text, onStop: { [weak self] in onStop(); self?.hide() }))
        let size = host.fittingSize
        // Above the target, inside its screen; below it when there is no room above.
        let screen = NSScreen.screens.first { $0.frame.intersects(frame) }?.visibleFrame ?? frame
        var origin = CGPoint(x: labelOnLeft ? frame.maxX - size.width : frame.minX, y: frame.maxY + 6)
        if origin.y + size.height > screen.maxY { origin.y = frame.minY - size.height - 6 }
        origin.x = min(max(origin.x, screen.minX + 4), screen.maxX - size.width - 4)
        pill.setFrame(CGRect(origin: origin, size: size), display: false)
        pill.contentView = host
        pill.alphaValue = 1
        pill.orderFrontRegardless()
        self.label = pill
    }

    /// Gone at once: before Chirkut clicks, so the click's hit test never lands on the overlay.
    public func hideNow() {
        hideTask?.cancel()
        [outline, label].compactMap { $0 }.forEach { $0.orderOut(nil) }
    }

    /// Hides it, fading unless Reduce Motion is on.
    public func hide(after delay: Duration = .zero) {
        hideTask?.cancel()
        hideTask = Task { @MainActor [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard let self, !Task.isCancelled else { return }
            let panels = [self.outline, self.label].compactMap { $0 }
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                panels.forEach { $0.orderOut(nil) }
            } else {
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.2
                    panels.forEach { $0.animator().alphaValue = 0 }
                }, completionHandler: { panels.forEach { $0.orderOut(nil) } })
            }
        }
    }

    /// Global top-left points to AppKit's bottom-left screen coordinates.
    static func appKit(_ rect: CGRect) -> CGRect {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        return CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func panel(clickable: Bool) -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Over apps, below the island (mainMenu + 3) and its menus.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = !clickable
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        return panel
    }
}

/// White on a thin dark edge, so it reads on light and dark windows alike; a faint fill, no glow.
private struct OutlineView: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.white.opacity(0.06))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.black.opacity(0.45), lineWidth: 4))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.95), lineWidth: 2).padding(1))
    }
}

/// "Click “Save Draft”" and Stop, as a capsule in the island's black.
private struct LabelView: View {
    let text: String
    let onStop: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.white)
                .lineLimit(1)
            Button(action: onStop) {
                Text("Stop")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.white.opacity(hovering ? 1 : 0.9)))
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .accessibilityIdentifier("overlay-stop")
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color.black.opacity(0.88)))
        .fixedSize()
    }
}
