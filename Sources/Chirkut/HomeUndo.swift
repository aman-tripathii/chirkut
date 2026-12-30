import AppKit
import Assistant
import NotchShell
import SwiftUI

/// What the user closed or moved, newest first; a click brings it back.
struct HomeUndo: View {
    let store: TakeBack
    let onTakeBack: (UUID) -> Void

    var body: some View {
        Group {
            if store.steps.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: "arrow.uturn.backward").font(.island(20)).foregroundStyle(.white.opacity(0.45))
                    Text(store.isOn ? "Nothing to undo" : "Undo is off").font(.island(14, weight: .semibold)).foregroundStyle(.white)
                    Text(store.isOn ? "Apps you close and files you move in Finder show here." : "Turn it on in Settings, Tools.")
                        .font(.island(12)).foregroundStyle(.white.opacity(0.5))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) { ForEach(store.steps) { UndoRow(step: $0, onTakeBack: onTakeBack) { store.forget($0) } } }
                }
                .scrollIndicators(.never)
            }
        }
        .accessibilityIdentifier("home-undo")
    }
}

private struct UndoRow: View {
    let step: TakeBackStep
    let onTakeBack: (UUID) -> Void
    let onForget: (UUID) -> Void
    @State private var hovered = false

    var body: some View {
        Button { onTakeBack(step.id) } label: {
            HStack(spacing: 9) {
                icon.frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(step.name).font(.island(13, weight: .semibold)).foregroundStyle(.white.opacity(0.92)).lineLimit(1).truncationMode(.middle)
                    Text(step.what).font(.island(11)).foregroundStyle(.white.opacity(0.45)).lineLimit(1)
                }
                Spacer(minLength: 4)
                if hovered { Text(step.verb).font(.island(11, weight: .semibold)).foregroundStyle(Color.agentAccent).fixedSize() }
            }
            .padding(.horizontal, 6).frame(height: 38)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white.opacity(hovered ? 0.08 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hovered = $0 }
        .contextMenu { Button("Remove from this list") { onForget(step.id) } }
        .help(step.moves.first.map { "From " + (($0.from as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath } ?? step.verb)
        .accessibilityLabel("\(step.verb) \(step.name)")
        .accessibilityIdentifier("home-undo-step")
    }

    @ViewBuilder private var icon: some View {
        if let app = step.app {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable()
        } else {
            Image(systemName: step.kind == .trash ? "trash" : step.kind == .rename ? "pencil" : step.moves.count > 1 ? "doc.on.doc" : "doc")
                .font(.island(14, weight: .medium)).foregroundStyle(.white.opacity(0.6))
        }
    }
}
