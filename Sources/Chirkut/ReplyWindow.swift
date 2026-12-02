import AgentBridge
import AppKit
import Observation
import SwiftUI

/// A small keyable panel under the notch for typing a reply to one session. The island itself can
/// never take keyboard focus, so typing happens here.
@MainActor
@Observable
final class ReplyModel {
    var text = ""
    var sessionTitle = ""
    var errorText: String?
    var sessionID: String?
}

@MainActor
final class ReplyWindowController {
    let model = ReplyModel()
    private var panel: NSPanel?
    /// Sends `text` to `sessionID`; returns an error message, or nil on success.
    var onSend: ((String, String) -> String?)?

    func show(sessionID: String, title: String) {
        model.sessionID = sessionID
        model.sessionTitle = title
        model.text = ""
        model.errorText = nil
        let panel = self.panel ?? makePanel()
        self.panel = panel
        if let screen = NSScreen.islandScreen {
            let top = screen.frame.maxY - (screen.notchGeometry.restingFrame.height + 8)
            panel.setFrameTopLeftPoint(NSPoint(x: screen.frame.midX - panel.frame.width / 2, y: top))
        }
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        panel?.orderOut(nil)
    }

    private func send() {
        guard let id = model.sessionID else { return }
        let text = model.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if let error = onSend?(id, text) {
            model.errorText = error
        } else {
            close()
        }
    }

    private func makePanel() -> NSPanel {
        let panel = KeyablePanel(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 96),
            styleMask: [.nonactivatingPanel, .fullSizeContentView, .borderless],
            backing: .buffered, defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: ReplyView(
            model: model,
            onSend: { [weak self] in self?.send() },
            onCancel: { [weak self] in self?.close() }
        ))
        return panel
    }
}

/// A borderless panel that can still take the keyboard.
private final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

struct ReplyView: View {
    let model: ReplyModel
    let onSend: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Reply to \(model.sessionTitle)")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
            HStack(spacing: 8) {
                TextField("Type a message for the agent", text: Binding(get: { model.text }, set: { model.text = $0 }))
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(.white)
                    .onSubmit(onSend)
                    .onExitCommand(perform: onCancel)
                    .accessibilityIdentifier("reply-input")
                Button("Send", action: onSend)
                    .buttonStyle(IslandPressStyle(prominent: true))
                    .disabled(model.text.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("reply-send")
            }
            if let error = model.errorText {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("reply-error")
            }
        }
        .padding(14)
        .frame(width: 460, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(.black))
    }
}

/// Capsule button that presses down on click (docs/DESIGN.md, Motion).
struct IslandPressStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: prominent ? .semibold : .regular))
            .foregroundStyle(prominent ? .black : .white)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Capsule().fill(prominent ? Color.white : Color.white.opacity(0.15)))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
