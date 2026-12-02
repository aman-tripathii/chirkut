import AppKit
import Assistant
import SwiftUI

/// The chat panel: a small floating window that can take keyboard focus (unlike the island).
@MainActor
final class ChatWindowController {
    private let store: ChatStore
    private let providers: ProviderSettings
    private var panel: NSPanel?

    init(store: ChatStore, providers: ProviderSettings) {
        self.store = store
        self.providers = providers
    }

    func toggle() {
        if let panel, panel.isVisible {
            panel.orderOut(nil)
        } else {
            show()
        }
    }

    func show() {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        // A menu-bar app must activate itself, or the text field never gets the keyboard.
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 520),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = "Chirkut"
        panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.minSize = NSSize(width: 360, height: 360)
        panel.contentView = NSHostingView(rootView: ChatView(store: store, providers: providers))
        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            panel.setFrameTopLeftPoint(NSPoint(x: frame.midX - 220, y: frame.maxY - 12))
        }
        return panel
    }
}

/// Transcript, status and composer. No `@State` (the CLT have no SwiftUI macro plugin): all state
/// lives in the observable `ChatStore`.
struct ChatView: View {
    let store: ChatStore
    let providers: ProviderSettings

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            transcript
            if let error = store.errorText {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .accessibilityIdentifier("chat-error")
            }
            Divider()
            composer
        }
        .frame(minWidth: 360, minHeight: 360)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(store.status.isReady ? Color.green : Color.orange)
                .frame(width: 7, height: 7)
            Picker("", selection: Binding(get: { providers.selectedID }, set: { providers.select($0) })) {
                ForEach(providers.choices, id: \.id) { choice in Text(choice.name).tag(choice.id) }
            }
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier("chat-provider")
            if store.provider.isOnDevice {
                Text("on this Mac")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("New chat") { store.newChat() }
                .buttonStyle(.borderless)
                .font(.system(size: 11))
                .accessibilityIdentifier("chat-new")
        }
        .padding(.horizontal, 14)
        .padding(.top, 30)
        .padding(.bottom, 8)
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if store.messages.isEmpty {
                        emptyState
                    }
                    ForEach(store.messages) { message in
                        bubble(message).id(message.id)
                    }
                }
                .padding(14)
            }
            .onChange(of: store.messages.last?.text) { _, _ in
                if let last = store.messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        switch store.status {
        case .ready:
            Text("Ask anything. Answers come from \(store.provider.displayName).")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        case .unavailable(let reason):
            Text(reason)
                .font(.system(size: 12))
                .foregroundStyle(.orange)
                .accessibilityIdentifier("chat-unavailable")
        }
    }

    private func bubble(_ message: ChatMessage) -> some View {
        let isUser = message.role == .user
        return HStack {
            if isUser { Spacer(minLength: 40) }
            Text(message.text.isEmpty ? "…" : message.text)
                .font(.system(size: 13))
                .textSelection(.enabled)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(isUser ? Color.accentColor.opacity(0.85) : Color.secondary.opacity(0.12))
                )
                .foregroundStyle(isUser ? Color.white : Color.primary)
            if !isUser { Spacer(minLength: 40) }
        }
    }

    private var composer: some View {
        HStack(spacing: 8) {
            TextField("Message Chirkut", text: Binding(get: { store.draft }, set: { store.draft = $0 }), axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...5)
                .onSubmit { store.send() }
                .accessibilityIdentifier("chat-input")
            if store.isResponding {
                Button("Stop") { store.stop() }
                    .accessibilityIdentifier("chat-stop")
            } else {
                Button("Send") { store.send() }
                    .disabled(!store.canSend)
                    .keyboardShortcut(.return, modifiers: .command)
                    .accessibilityIdentifier("chat-send")
            }
        }
        .padding(12)
    }
}
