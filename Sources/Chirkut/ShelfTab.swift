import AppKit
import Assistant
import NotchShell
import Observation
import QuickLookThumbnailing
import SwiftUI

/// What the Shelf tab's field and buttons are doing.
@MainActor
@Observable
final class ShelfDesk {
    let shelf: Shelf
    /// The question being typed; nil while the field is closed.
    var draft: String?
    /// "Making a zip…", or what went wrong.
    private(set) var note: String?
    private(set) var isBusy = false

    init(shelf: Shelf) { self.shelf = shelf }

    func say(_ text: String?) { note = text }

    /// One of the shelf's own buttons: no model, and one at a time.
    func run(_ title: String, _ work: @escaping @MainActor () async throws -> String) {
        guard !isBusy else { return }
        isBusy = true
        note = title
        Task {
            do { note = try await work() } catch { note = (error as? ToolFailure)?.message ?? error.localizedDescription }
            isBusy = false
        }
    }
}

/// The Shelf tab: the files dropped on the notch, and one line to say what to do with them.
struct ShelfTab: View {
    let notch: NotchController
    let desk: ShelfDesk
    let log: AssistantUndoLog
    /// The cloud model that would answer, when it is one: what it reads goes there.
    let cloud: () -> String?
    let onAsk: (String) -> Void
    let onTyping: (Bool) -> Void

    private var shelf: Shelf { desk.shelf }

    var body: some View {
        VStack(spacing: 10) {
            if shelf.items.isEmpty || notch.state.isDropping { target } else { files; ask; actions }
        }
        .padding(.horizontal, 4)
        .onAppear { shelf.refresh() }
        .accessibilityIdentifier("shelf-tab")
    }

    private var target: some View {
        VStack(spacing: 8) {
            Image(systemName: "tray.and.arrow.down").font(.island(24)).foregroundStyle(notch.state.isDropping ? Color.agentAccent : .white.opacity(0.4))
            Text(notch.state.isDropping ? "Let go to put them here" : "Drop files on the notch").font(.island(14, weight: .semibold)).foregroundStyle(.white)
            Text("Then tell Chirkut what to do with them. They stay where they are.").font(.island(12)).foregroundStyle(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(notch.state.isDropping ? Color.agentAccent : .white.opacity(0.2), style: StrokeStyle(lineWidth: 1.4, dash: [6, 5])))
        .accessibilityIdentifier("shelf-empty")
    }

    private var files: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 8) {
                ForEach(shelf.items) { item in ShelfTile(url: item.url) { shelf.remove(item.id) } }
            }
        }
        .scrollIndicators(.never)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 100)
    }

    private var ask: some View {
        HStack(spacing: 8) {
            Image(systemName: "text.bubble").font(.island(12, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
            if let draft = desk.draft {
                IslandTextField(placeholder: "What should I do with \(what)?", text: draft, onChange: { desk.draft = $0 },
                                onSubmit: { let text = desk.draft ?? ""; desk.draft = nil; onAsk(text) },
                                onCancel: { desk.draft = nil; onTyping(false) })
                    .frame(height: 20)
            } else {
                // A drop must not take the keyboard from the app in front; a click here does.
                Button { desk.draft = "" } label: {
                    Text("What should I do with \(what)?").font(.island(13)).foregroundStyle(.white.opacity(0.4))
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("shelf-ask")
            }
        }
        .padding(.horizontal, 12).frame(height: 34)
        .background(Capsule().fill(.white.opacity(0.08)))
    }

    private var what: String { shelf.items.count == 1 ? "this file" : "these \(shelf.items.count) files" }

    private var actions: some View {
        HStack(spacing: 6) {
            chip("Summarise", "text.alignleft", "shelf-summarise") { onAsk(shelf.items.count == 1 ? "Summarise this file." : Shelf.defaultQuestion) }
            chip("Zip", "doc.zipper", "shelf-zip") {
                desk.run("Making a zip…") { let made = try await shelf.zipAll(log: log); return "Made \(made.lastPathComponent)" }
            }
            if shelf.urls.allSatisfy(Self.canBeJPEG) {
                chip("To JPEG", "photo", "shelf-jpeg") {
                    desk.run("Converting…") { let made = try await shelf.convertAll(to: "jpeg", log: log); return "Made \(made.count == 1 ? made[0].lastPathComponent : "\(made.count) pictures")" }
                }
            }
            chip("AirDrop", "airplayaudio", "shelf-airdrop") {
                guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: shelf.urls) else { return desk.say("AirDrop is not available") }
                service.perform(withItems: shelf.urls)
            }
            Spacer(minLength: 8)
            if let note = desk.note ?? cloud().map({ "\($0) gets what it reads" }) {
                Text(note).font(.island(11)).foregroundStyle(.white.opacity(0.5)).lineLimit(1).truncationMode(.middle).help(note)
                    .accessibilityIdentifier("shelf-note")
            }
            chip("Clear", nil, "shelf-clear") { shelf.clear(); desk.say(nil) }.help("Takes them off the shelf. The files stay.")
        }
        .disabled(desk.isBusy)
    }

    private func chip(_ title: String, _ symbol: String?, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.island(11, weight: .semibold)) }
                Text(title).font(.island(12, weight: .medium)).lineLimit(1)
            }
            .foregroundStyle(.white.opacity(0.85)).padding(.horizontal, 11).frame(height: 26)
            .background(Capsule().fill(.white.opacity(0.1))).contentShape(Capsule()).fixedSize()
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityIdentifier(id)
    }

    /// Pictures that are not JPEG already.
    static func canBeJPEG(_ url: URL) -> Bool { ["png", "heic", "heif", "tiff", "tif", "webp", "bmp", "gif"].contains(url.pathExtension.lowercased()) }
}

/// One file: its picture and name. A click opens it, and it can be dragged out again.
private struct ShelfTile: View {
    let url: URL
    let onRemove: () -> Void
    @State private var hovered = false
    @State private var picture: NSImage?

    var body: some View {
        Button { NSWorkspace.shared.open(url) } label: {
            VStack(spacing: 5) {
                Image(nsImage: picture ?? NSWorkspace.shared.icon(forFile: url.path)).resizable().aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous)).frame(width: 64, height: 52)
                Text(url.lastPathComponent).font(.island(11)).foregroundStyle(.white.opacity(0.85))
                    .lineLimit(2).truncationMode(.middle).multilineTextAlignment(.center).frame(height: 28, alignment: .top)
            }
            .frame(width: 84).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(hovered ? 0.1 : 0.04)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            if hovered {
                Button(action: onRemove) {
                    Image(systemName: "xmark").font(.island(8, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 18, height: 18).background(Circle().fill(Color(white: 0.3))).contentShape(Circle())
                }
                .buttonStyle(.plain).padding(3).help("Take it off the shelf").accessibilityLabel("Take \(url.lastPathComponent) off the shelf")
            }
        }
        .onHover { hovered = $0 }
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .contextMenu {
            Button("Open") { NSWorkspace.shared.open(url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Take off the shelf", action: onRemove)
        }
        .help(url.lastPathComponent)
        .task(id: url) {
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 64, height: 52), scale: 2, representationTypes: .thumbnail)
            picture = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
        }
        .accessibilityIdentifier("shelf-file")
    }
}
