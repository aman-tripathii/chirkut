import AppKit
import SwiftUI

/// What the character says, on a scrap of paper beside its head.
@MainActor
final class CreatureBubble {
    struct Choice: Identifiable {
        let id = UUID()
        let title: String
        let action: () -> Void
    }

    static let width: CGFloat = 250
    private var panel: NSPanel?
    private var size = CGSize.zero
    private(set) var isShown = false

    func show(_ text: String, choices: [Choice] = [], onPress: (() -> Void)? = nil) {
        let view = NSHostingView(rootView: BubbleView(text: text, choices: choices, onPress: onPress))
        size = view.fittingSize
        let panel = self.panel ?? Self.makePanel()
        self.panel = panel
        panel.contentView = view
        panel.setContentSize(size)
        panel.ignoresMouseEvents = choices.isEmpty && onPress == nil
        isShown = true
    }

    func hide() {
        isShown = false
        panel?.orderOut(nil)
    }

    /// Keeps it beside the head, on the side with more room, inside the screen.
    func follow(head: CGRect, in screen: CGRect) {
        guard isShown, let panel else { return }
        let onRight = head.midX < screen.midX, x = onRight ? head.maxX + 4 : head.minX - 4 - size.width
        let origin = CGPoint(x: min(max(x, screen.minX + 4), screen.maxX - size.width - 4).rounded(), y: min(max(head.midY - size.height / 2, screen.minY + 4), screen.maxY - size.height - 4).rounded())
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 4)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        return panel
    }
}

private struct BubbleView: View {
    let text: String
    let choices: [CreatureBubble.Choice]
    let onPress: (() -> Void)?
    /// As wide as its longest line, up to the limit. Given outright: left to find its own width,
    /// SwiftUI measured long text at the wrong height and cut it off.
    private var width: CGFloat {
        let rounded = NSFont.systemFont(ofSize: 12.5, weight: .semibold), font = rounded.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 12.5) } ?? rounded
        let lines = text.components(separatedBy: .newlines) + choices.map(\.title)
        return min(CreatureBubble.width, (lines.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0).rounded(.up) + 28)
    }
    private let ink = Color(red: 0.08, green: 0.06, blue: 0.05)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !text.isEmpty {
                Text(text).font(.system(size: 12.5, weight: .medium, design: .rounded)).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(choices) { choice in
                Button(action: choice.action) {
                    Text(choice.title).font(.system(size: 12, weight: .semibold, design: .rounded)).lineLimit(1).truncationMode(.middle).underline()
                }
                .buttonStyle(.plain)
            }
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(width: width, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(red: 0.984, green: 0.918, blue: 0.827), in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(ink.opacity(0.75), lineWidth: 1.5) }
        .contentShape(.rect)
        .onTapGesture { onPress?() }
        .accessibilityIdentifier("creature-bubble")
    }
}
