import AppKit
import Assistant
import NotchShell
import SwiftUI

/// The Clipboard tab: what the user copied, newest first. A click copies it again; the arrow, or Return in the
/// search field, also pastes it into the app in front.
struct ClipsTab: View {
    let store: ClipStore
    let onPaste: (Clip) -> Void
    let onTyping: (Bool) -> Void
    /// The row the pointer was on last: the preview shows it, or the first one.
    @State private var pointed: UUID?

    var body: some View {
        switch store.access {
        case .off:
            notice("Keep what you copy, to find and paste it again. It stays on this Mac. Copies that password managers mark as secret, and keys Chirkut recognises, are never kept.",
                   button: "Turn on", id: "clips-turn-on") { store.setOn(true) }
        case .blocked:
            notice("macOS keeps the clipboard from Chirkut. In Privacy & Security, under Paste from Other Apps, set Chirkut to Allow.",
                   button: "Open Privacy Settings", id: "clips-open-settings") { GeneralPage.openPrivacy("Privacy_Pasteboard") }
        case .on: list
        }
    }

    private var list: some View {
        let shown = store.shown
        return VStack(spacing: 8) {
            search
            if shown.isEmpty {
                Text(store.history.clips.isEmpty ? "Copy something and it shows here." : "Nothing you copied matches.")
                    .font(.island(12)).foregroundStyle(.white.opacity(0.5))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(alignment: .top, spacing: 12) {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(shown) { clip in
                                ClipRow(clip: clip, images: store.images, isCopied: store.copied == clip.id, onCopy: { store.copy(clip) }, onPaste: { onPaste(clip) },
                                        onPin: { store.togglePin(clip.id) }, onDelete: { store.remove(clip.id) }, onHover: { pointed = clip.id })
                            }
                        }
                    }
                    .scrollIndicators(.never)
                    if let clip = shown.first(where: { $0.id == pointed }) ?? shown.first {
                        ClipPreview(clip: clip, images: store.images).frame(width: 200)
                    }
                }
            }
        }
        .padding(.horizontal, 4)
        .accessibilityIdentifier("clips-tab")
    }

    @ViewBuilder private var search: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.island(12, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
            if let query = store.query {
                IslandTextField(placeholder: "Search, Return to paste the first", text: query, onChange: { store.query = $0 },
                                onSubmit: { if let first = store.shown.first { onPaste(first) } },
                                onCancel: { store.query = nil; onTyping(false) })
                    .frame(height: 20)
            } else {
                // Opening the tab must not take the keyboard; a click here does.
                Button { store.query = "" } label: {
                    Text("Search what you copied").font(.island(13)).foregroundStyle(.white.opacity(0.4))
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("clips-search")
            }
        }
        .padding(.horizontal, 12).frame(height: 32)
        .background(Capsule().fill(.white.opacity(0.08)))
    }

    private func notice(_ text: String, button: String, id: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 10) {
            Image(systemName: IslandTab.clipboard.symbol).font(.island(22)).foregroundStyle(.white.opacity(0.4))
            Text(text).font(.island(12)).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center).frame(maxWidth: 380)
            Button(button, action: action)
                .buttonStyle(PressScaleStyle())
                .font(.island(12, weight: .medium))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(.white.opacity(0.14), in: Capsule())
                .accessibilityIdentifier(id)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The whole copy beside the list: a picture, or the first lines of the text.
private struct ClipPreview: View {
    let clip: Clip
    let images: ClipImages

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let name = clip.image {
                ClipPicture(name: name, images: images, pixels: 600).frame(maxWidth: .infinity, maxHeight: .infinity)
                Text(clip.text).font(.island(11)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
            } else {
                Text(String((clip.paths.isEmpty ? clip.text : clip.paths.joined(separator: "\n")).prefix(1_000)))
                    .font(.island(12)).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).clipped()
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.05)))
        .accessibilityIdentifier("clips-preview")
    }
}

/// A kept picture at the size it is shown, read beside the main thread.
private struct ClipPicture: View {
    let name: String
    let images: ClipImages
    let pixels: Int
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            } else {
                Color.clear
            }
        }
        .task(id: name) {
            let (name, images, pixels) = (name, images, pixels)
            image = await Task.detached(priority: .userInitiated) { images.thumbnail(name, pixels: pixels) }.value
        }
    }
}

private struct ClipRow: View {
    let clip: Clip
    let images: ClipImages
    let isCopied: Bool
    let onCopy: () -> Void
    let onPaste: () -> Void
    let onPin: () -> Void
    let onDelete: () -> Void
    let onHover: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onCopy) {
                HStack(spacing: 10) {
                    icon.frame(width: 18, height: 18)
                    if let name = clip.image { ClipPicture(name: name, images: images, pixels: 120).frame(width: 40, height: 26) }
                    Text(clip.line).font(.island(13)).foregroundStyle(.white.opacity(0.92)).lineLimit(1).truncationMode(clip.kind == .link ? .middle : .tail)
                    Spacer(minLength: 8)
                    if !hovered || isCopied {
                        Text(isCopied ? "Copied" : age)
                            .font(.island(11)).foregroundStyle(isCopied ? Color.agentAccent : .white.opacity(0.4)).lineLimit(1).fixedSize()
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Copy \(clip.line)")
            if hovered && !isCopied { small("arrow.turn.down.left", "Paste", onPaste) }
            if hovered && !isCopied || clip.pinned { small(clip.pinned ? "pin.fill" : "pin", clip.pinned ? "Unpin" : "Pin", onPin) }
        }
        .padding(.horizontal, 10).frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(hovered ? 0.08 : 0)))
        .onHover { hovered = $0; if $0 { onHover() } }
        .contextMenu {
            Button("Paste", action: onPaste)
            Button(clip.pinned ? "Unpin" : "Pin", action: onPin)
            Button("Delete", role: .destructive, action: onDelete)
        }
    }

    private var age: String {
        clip.date.timeIntervalSinceNow > -60 ? "Now" : clip.date.formatted(.relative(presentation: .numeric, unitsStyle: .narrow))
    }

    @ViewBuilder private var icon: some View {
        if let app = clip.app, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
        } else {
            Image(systemName: clip.kind == .link ? "link" : clip.kind == .file ? "doc" : clip.kind == .image ? "photo" : "text.alignleft")
                .font(.island(12, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
        }
    }

    private func small(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.island(11, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
                .frame(width: 24, height: 24).background(Circle().fill(.white.opacity(0.08))).contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .help(label).accessibilityLabel(label)
    }
}

/// Settings › Tools: the switch, how long copies stay, and clearing them.
struct ClipSettings: View {
    let store: ClipStore
    @State private var asksToClear = false

    var body: some View {
        SKCard(title: "Clipboard history") {
            SKLine(label: "Keep what I copy", sub: store.access == .blocked ? "macOS keeps the clipboard from Chirkut." : nil,
                   info: "Text, links, files and pictures you copy, kept on this Mac. The words in a picture are read here too, so a search finds it. Never kept: copies a password manager marks as secret, and keys Chirkut recognises. A password copied from a web page looks like any other word, so it is kept. If you ask Chirkut about something you copied while a cloud model is answering, the matching copies go to that model.") {
                if store.access == .blocked {
                    Button("Allow") { GeneralPage.openPrivacy("Privacy_Pasteboard") }.buttonStyle(.skDark).accessibilityIdentifier("clips-allow")
                }
                SKSwitch(isOn: Binding(get: { store.isOn }, set: { store.setOn($0) }), id: "clips-on")
            }
            SKLine(label: "Keep copies for", info: "Pinned copies stay until you delete them. At most \(ClipHistory.limit) others are kept, \(ClipHistory.imageLimit) of them pictures.") {
                SKSegmented(selection: Binding(get: { store.days }, set: { store.days = $0 }),
                            options: ClipStore.keepChoices.map { ($0, $0 == 1 ? "1 day" : "\($0) days") })
                    .accessibilityIdentifier("clips-days")
            }
            if !store.history.clips.isEmpty {
                SKLine(label: "\(store.history.clips.count) kept now") {
                    Button("Clear") { asksToClear = true }.buttonStyle(.skOutline).accessibilityIdentifier("clips-clear")
                        .confirmationDialog("Delete everything in the clipboard history, pinned copies too?", isPresented: $asksToClear) {
                            Button("Delete all", role: .destructive) { store.clear() }
                        }
                }
            }
        }
    }
}
