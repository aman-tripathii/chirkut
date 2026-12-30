import AppKit

/// Files dragged onto the notch. The panel is the drop target, so the whole island takes them, whatever tab is open;
/// the app reads the pasteboard, because only it knows where files without a place of their own should go.
extension NotchPanel {
    /// Files, and what stands in for one: a promise (Mail, Photos, a screenshot's thumbnail) or a bare picture from a web page.
    static let dropTypes: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }

    @objc func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { offer(sender, entering: true) }
    @objc func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { offer(sender, entering: false) }
    @objc func draggingExited(_ sender: (any NSDraggingInfo)?) { onDrag?(.left) }
    @objc func draggingEnded(_ sender: any NSDraggingInfo) { onDrag?(.left) }
    @objc func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool { true }
    @objc func performDragOperation(_ sender: any NSDraggingInfo) -> Bool { onDrag?(.dropped(sender.draggingPasteboard)) ?? false }

    private func offer(_ sender: any NSDraggingInfo, entering: Bool) -> NSDragOperation {
        // A file dragged out of the shelf and back is there already.
        guard sender.draggingSource == nil, sender.draggingPasteboard.availableType(from: Self.dropTypes) != nil else { return [] }
        if entering, onDrag?(.entered) != true { return [] }
        return sender.draggingSourceOperationMask.contains(.copy) ? .copy : .generic
    }
}

enum PanelDrag { case entered, left, dropped(NSPasteboard) }

extension NotchController {
    /// How long the island waits for a drag that slipped off its edge.
    static let dropGrace: Duration = .milliseconds(500)

    /// Files over the island: it opens on the shelf, and goes back to what it showed when they leave again.
    func drag(_ drag: PanelDrag) -> Bool {
        dropTask?.cancel()
        switch drag {
        case .entered:
            guard onFiles != nil, state.visibleTabs.contains(.shelf) else { return false }
            guard !state.isDropping else { return true }
            tabBeforeDrop = state.selectedTab
            state.isDropping = true
            selectTab(.shelf)
            dropChanged()
        case .left:
            guard state.isDropping else { return true }
            dropTask = Task { [weak self] in
                try? await Task.sleep(for: Self.dropGrace)
                guard !Task.isCancelled, let self, self.state.isDropping else { return }
                self.state.isDropping = false
                if let tab = self.tabBeforeDrop, self.state.selectedTab == .shelf { self.selectTab(tab) }
                self.dropChanged()
            }
        case .dropped(let pasteboard):
            state.isDropping = false
            guard onFiles?(pasteboard) == true else { dropChanged(); return false }
            // Stays open to say what to do with them, until the pointer has been over it and left.
            open(tab: .shelf)
            // The pointer came in with the drag, so no hover said so.
            setHovering(true)
        }
        return true
    }
}
