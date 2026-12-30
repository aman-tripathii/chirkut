import AppKit

/// The borderless window that draws the island.
///
/// It never activates the app or takes keyboard focus, so hovering or clicking it does not pull
/// the user out of the app they are in. It shows on every Space and above full-screen apps.
final class NotchPanel: NSPanel {
    init(contentRect: CGRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        // Above the menu bar, so the island covers the cutout's surroundings cleanly.
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        registerForDraggedTypes(Self.dropTypes)
    }

    /// Files dragged over the island (FileDrop.swift). For `.entered`, whether they are wanted.
    var onDrag: ((PanelDrag) -> Bool)?

    /// Key only when a text field inside is clicked (`becomesKeyOnlyIfNeeded`), and never
    /// activating Chirkut (`.nonactivatingPanel`): typing in the island without pulling the user
    /// out of their app. The Spotlight arrangement, as OpenNotch (MIT) uses it.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// The island belongs over the menu bar, so macOS's rule that keeps windows below it must never
    /// apply. It was seen applied to this panel (2026-12-07, macOS 27.3) with no clear trigger.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /// Escape that no field handled (e.g. the chat box): the controller hands the keyboard back.
    var onEscape: (() -> Void)?

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}
