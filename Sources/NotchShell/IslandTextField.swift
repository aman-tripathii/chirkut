import AppKit
import SwiftUI

/// A one-line text field for the island that takes focus as soon as it appears. AppKit-backed,
/// because SwiftUI's focus tools are macros the Command Line Tools cannot expand.
public struct IslandTextField: NSViewRepresentable {
    let placeholder: String
    let text: String
    let onChange: (String) -> Void
    let onSubmit: () -> Void
    let onCancel: () -> Void

    public init(placeholder: String, text: String, onChange: @escaping (String) -> Void,
                onSubmit: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.placeholder = placeholder
        self.text = text
        self.onChange = onChange
        self.onSubmit = onSubmit
        self.onCancel = onCancel
    }

    public func makeNSView(context: Context) -> NSTextField {
        let size = max(9, 13 + IslandStyle.current.textOffset)
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: size)
        field.textColor = .white
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [.foregroundColor: NSColor.white.withAlphaComponent(0.4), .font: NSFont.systemFont(ofSize: size)]
        )
        field.delegate = context.coordinator
        field.setAccessibilityIdentifier("island-text-field")
        DispatchQueue.main.async {
            field.window?.makeKey()
            field.window?.makeFirstResponder(field)
        }
        return field
    }

    public func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }

    public func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    @MainActor
    public final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: IslandTextField

        init(parent: IslandTextField) {
            self.parent = parent
        }

        public func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.onChange(field.stringValue)
        }

        public func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                parent.onSubmit()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onCancel()
                return true
            default:
                return false
            }
        }
    }
}
