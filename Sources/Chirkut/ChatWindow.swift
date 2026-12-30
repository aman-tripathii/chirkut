import AppKit
import Assistant
import SwiftUI

/// Transcript, status and composer. No `@State` (the CLT have no SwiftUI macro plugin): all state
/// lives in the observable `ChatStore`.
struct ChatView: View {
    let store: ChatStore
    let providers: ProviderSettings
    /// Drawn inside the island's Chat tab rather than a window: tighter header, no minimum size.
    var inIsland = false
    /// Starts push-to-talk, or stops it and sends what was heard.
    var onVoice: (() -> Void)?
    /// Opens Settings › Models, when there is no brain to answer.
    var onChooseBrain: (() -> Void)?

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
            if let selection = store.selection { chip(selection) }
            if !store.files.isEmpty { filesChip }
            composer
        }
        .frame(minWidth: inIsland ? nil : 360, minHeight: inIsland ? nil : 360)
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
            if !store.history.isEmpty {
                Menu {
                    ForEach(store.history.prefix(15)) { chat in
                        Button("\(hinglish ? Hinglish.write(chat.title) : chat.title)  ·  \(chat.updated.formatted(.relative(presentation: .named)))") { store.open(chat.id) }
                    }
                    if store.history.contains(where: { $0.id == store.chatID }) {
                        Divider()
                        Button("Delete this chat", role: .destructive) { store.deleteChat(store.chatID) }
                    }
                } label: {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 12))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Past chats")
                .accessibilityLabel("Past chats")
                .accessibilityIdentifier("chat-history")
            }
            Button("New chat") { store.newChat() }
                .buttonStyle(.borderless)
                .font(.system(size: 11))
                .accessibilityIdentifier("chat-new")
        }
        .padding(.horizontal, 14)
        .padding(.top, inIsland ? 2 : 30)
        .padding(.bottom, 8)
    }

    @AppStorage(Hinglish.key) private var hinglish = true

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
            VStack(alignment: .leading, spacing: 8) {
                Text(reason)
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("chat-unavailable")
                if let onChooseBrain {
                    Text("Or download a model that runs on this Mac, about 1 to 3 GB, once.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                    Button("Choose a brain", action: onChooseBrain).accessibilityIdentifier("chat-choose-brain")
                }
            }
        }
    }

    private func bubble(_ message: ChatMessage) -> some View {
        let isUser = message.role == .user
        return HStack {
            if isUser { Spacer(minLength: 40) }
            VStack(alignment: .trailing, spacing: 4) {
                if let selection = message.selection {
                    Text("\u{201C}\(selection.excerpt)\u{201D}").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                        .multilineTextAlignment(.trailing)
                }
                if let files = message.files {
                    Label(files.count == 1 ? files[0].name : "\(files.count) files", systemImage: "doc").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        .help(files.map(\.name).joined(separator: "\n"))
                }
            Text(message.text.isEmpty ? "…" : hinglish ? Hinglish.write(Acting.hidden(message.text)) : Acting.hidden(message.text))
                .font(.system(size: 13))
                .textSelection(.enabled)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(isUser ? Color.accentColor.opacity(0.85) : Color.secondary.opacity(0.12))
                )
                .foregroundStyle(isUser ? Color.white : Color.primary)
            }
            if !isUser { Spacer(minLength: 40) }
        }
    }

    /// The selected text the next question is about (⌃⌥/), with a way to drop it.
    private func chip(_ selection: Selection) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "text.quote").font(.system(size: 11)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(selection.excerpt).font(.system(size: 12)).lineLimit(2)
                Text(selection.app.map { "Selected in \($0). Ask about it, or press Return to explain it." } ?? "Ask about it, or press Return to explain it.")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button { store.selection = nil } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)) }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help("Don't ask about this").accessibilityLabel("Remove the selection")
                .accessibilityIdentifier("chat-selection-remove")
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.12)))
        .padding(.horizontal, 12).padding(.top, 10)
        .accessibilityIdentifier("chat-selection")
    }

    /// The files from the shelf the next question is about.
    private var filesChip: some View {
        HStack(spacing: 8) {
            Image(systemName: "doc").font(.system(size: 11)).foregroundStyle(.secondary)
            Text(store.files.count == 1 ? store.files[0].name : "\(store.files.count) files from the shelf").font(.system(size: 12)).lineLimit(1)
            Spacer(minLength: 0)
            Button { store.files = [] } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)) }
                .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Ask without the files")
                .accessibilityIdentifier("chat-files-remove")
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.12)))
        .padding(.horizontal, 12).padding(.top, 10)
        .accessibilityIdentifier("chat-files")
    }

    private var composer: some View {
        HStack(spacing: 8) {
            if let onVoice {
                Button(action: onVoice) {
                    Image(systemName: store.isListening ? "waveform" : "mic")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(store.isListening ? Color.red : Color.secondary)
                        .symbolEffect(.variableColor.iterative, isActive: store.isListening)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help(store.isListening ? "Stop and send" : "Speak (or hold \(ShortcutMap.load().combo(for: .talkWhileHeld)?.display ?? "the talk shortcut")). Heard on this Mac only.")
                .accessibilityIdentifier("chat-voice")
            }
            TextField(store.isListening ? "Listening…" : "Message Chirkut", text: Binding(get: { store.draft }, set: { store.draft = $0 }), axis: .vertical)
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
