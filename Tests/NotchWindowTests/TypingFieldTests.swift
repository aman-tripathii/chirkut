import AppKit
import SwiftUI
import Testing
@testable import NotchShell

/// A target of its own: building a window holds the main thread, which upsets NotchShellTests' timing.
///
/// ⌃⌥C opens Chat ready to type: the island must find SwiftUI's text field in its AppKit tree.
@Suite("Opening a tab to type")
@MainActor
struct TypingFieldTests {
    @Test("A growing SwiftUI text field, like Chat's, is found and can take the cursor")
    func findsField() {
        // Chat's shape: selectable text above, then the field.
        let view = NSHostingView(rootView: VStack {
            ScrollView { Text("An earlier answer").textSelection(.enabled) }
            TextField("Message", text: .constant(""), axis: .vertical).textFieldStyle(.plain).lineLimit(1...5)
        }.frame(width: 300, height: 200))
        view.frame = CGRect(x: 0, y: 0, width: 300, height: 200)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        let field = NotchController.textInput(in: view)
        #expect(field != nil)
        if let field { #expect(window.makeFirstResponder(field)) }
    }
}
