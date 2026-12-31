import AppKit

// Suite Desk: a stand-in app for the multi-step tasks of the Mac task suite (TaskSuite.swift).
// It copies the shape of the situations an assistant meets in real apps (a mail draft, a file
// rename, a note edit, a form, a canvas with nothing in the Accessibility tree, a menu command,
// a value carried from another app, a settings switch) without touching any of the user's own
// mail, files or notes. Everything it holds is saved as JSON after each change, so the suite
// checks exactly what happened instead of guessing from the screen.
//
//   suite-desk --state <path>     where the state goes (the suite deletes it between runs)
//   suite-desk --tab Canvas       open on that tab (the click rehearsal starts on the canvas)
//
// For the click rehearsal it also writes every mouse click and key press it receives ("events": its own
// timestamp in system uptime, where it landed in global top-left points, and whether it carried Chirkut's
// tag) and where the canvas circles are on screen ("targets"), so a click's latency and miss can be measured.
//
// Development only: built and wrapped as "Suite Desk.app" by scripts/suite-desk.sh, never shipped.

@MainActor
final class Desk: NSObject, NSApplicationDelegate, NSTableViewDataSource, NSTableViewDelegate {
    let statePath: String?
    let startTab: String?
    var window: NSWindow!
    var tabs: NSTabView!
    var canvas: Canvas?
    /// The last 100 inputs received, newest last.
    var events: [[String: Any]] = []
    var lastWritten = ""

    // State the suite reads.
    var drafts: [[String: String]] = []
    var files = ["report-old.txt", "budget.xlsx", "photo.png"]
    var signup: [String: Any]?
    var canvasHit: String?
    var archived = false
    var amount = ""
    var starred = false
    let raw = RawField()
    var cardIn = "todo"
    var hovered = false

    // Controls.
    let to = NSTextField(), subject = NSTextField(), body = NSTextView()
    let table = NSTableView(), newName = NSTextField()
    let note = NSTextView()
    let name = NSTextField(), city = NSTextField(), newsletter = NSButton(checkboxWithTitle: "Newsletter", target: nil, action: nil)
    let amountField = NSTextField()
    let autoSync = NSButton(checkboxWithTitle: "Auto Sync", target: nil, action: nil)
    let badges = NSButton(checkboxWithTitle: "Show Badges", target: nil, action: nil)

    init(statePath: String?, startTab: String?) { self.statePath = statePath; self.startTab = startTab }

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        tabs = NSTabView()
        for (title, view) in [("Mail", mailPane()), ("Files", filesPane()), ("Note", notePane()), ("Sign-up", formPane()),
                              ("Canvas", canvasPane()), ("Amount", amountPane()), ("Settings", settingsPane()), ("Raw", rawPane()), ("Board", boardPane()), ("Inbox", inboxPane())] {
            let item = NSTabViewItem(identifier: title)
            item.label = title
            item.view = view
            tabs.addTabViewItem(item)
        }
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 330), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Suite Desk"
        window.contentView = tabs
        // The bottom right corner, at every launch: the bench starts it for each job, and a window in the middle of
        // the screen is in the way of whoever uses that Mac meanwhile.
        if let screen = NSScreen.main?.visibleFrame {
            window.setFrameOrigin(NSPoint(x: screen.maxX - window.frame.width - 16, y: screen.minY + 16))
        }
        if let startTab, let item = tabs.tabViewItems.first(where: { $0.label == startTab }) { tabs.selectTabViewItem(item) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        save()
        // Text views and switches change without a button: their state is read twice a second.
        Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in MainActor.assumeIsolated { self.save() } }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    // MARK: Panes

    func mailPane() -> NSView {
        body.isRichText = false
        body.setAccessibilityLabel("Message")
        let star = StarButton { [weak self] in self?.starred.toggle(); self?.save() }
        return stack([labelled("To", to), labelled("Subject", subject), scrolled(body, height: 120),
                      NSStackView(views: [button("Save Draft", #selector(saveDraft)), star])])
    }

    func filesPane() -> NSView {
        let column = NSTableColumn(identifier: .init("name"))
        column.title = "Name"
        column.width = 300
        table.addTableColumn(column)
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel("Files")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.heightAnchor.constraint(equalToConstant: 130).isActive = true
        return stack([scroll, labelled("New Name", newName), button("Rename", #selector(rename))])
    }

    func notePane() -> NSView {
        note.isRichText = false
        note.string = "Groceries\nbuy milk\ncall the plumber"
        note.setAccessibilityLabel("Note")
        return stack([scrolled(note, height: 200)])
    }

    func formPane() -> NSView {
        stack([labelled("Name", name), labelled("City", city), newsletter, button("Submit", #selector(submit))])
    }

    func canvasPane() -> NSView {
        let canvas = Canvas { [weak self] hit in self?.canvasHit = hit; self?.save() }
        self.canvas = canvas
        canvas.heightAnchor.constraint(equalToConstant: 240).isActive = true
        canvas.widthAnchor.constraint(equalToConstant: 560).isActive = true
        return stack([canvas])
    }

    func amountPane() -> NSView {
        stack([labelled("Amount", amountField), button("Save Amount", #selector(saveAmount))])
    }

    func boardPane() -> NSView {
        let board = Board(onDrop: { [weak self] column in self?.cardIn = column; self?.save() },
                          onHover: { [weak self] in self?.hovered = true; self?.save() })
        board.widthAnchor.constraint(equalToConstant: 560).isActive = true
        board.heightAnchor.constraint(equalToConstant: 240).isActive = true
        return stack([board])
    }

    /// Messages to read, for the long jobs (Phase 7): a job reads a fact here and acts on it in another tab.
    /// Read-only, so the facts are the same in every run. One line each, under 60 characters, because
    /// the snapshot lists only short shown text (UIWalk.shownText).
    static let inbox = [
        "meera@example.com: INV-31, please pay 1,250 rupees",
        "kabir@example.com: INV-32, design work, 3,400 rupees",
        "ravi@example.com: Lunch Friday, can we move it to 2 pm?",
        "office@example.com: our office has moved to Nagpur",
    ]

    func inboxPane() -> NSView {
        stack([NSTextField(labelWithString: "Messages")] + Self.inbox.map { NSTextField(labelWithString: $0) })
    }

    func rawPane() -> NSView {
        raw.onChange = { [weak self] in self?.save() }
        return stack([NSTextField(labelWithString: "Raw text"), raw])
    }

    func settingsPane() -> NSView {
        autoSync.state = .on
        badges.state = .off
        return stack([autoSync, badges])
    }

    func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Suite Desk", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        // Edit, as every Mac app has it: ⌘V reaches a field's paste through this menu.
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        main.addItem(editItem)
        let deskItem = NSMenuItem()
        let deskMenu = NSMenu(title: "Desk")
        let archive = NSMenuItem(title: "Archive All", action: #selector(archiveAll), keyEquivalent: "a")
        archive.keyEquivalentModifierMask = [.command, .shift]
        archive.target = self
        deskMenu.addItem(archive)
        deskItem.submenu = deskMenu
        main.addItem(deskItem)
        NSApp.mainMenu = main
    }

    // MARK: Actions

    @objc func saveDraft() {
        drafts.append(["to": to.stringValue, "subject": subject.stringValue, "body": body.string])
        save()
    }

    @objc func rename() {
        let row = table.selectedRow
        let wanted = newName.stringValue.trimmingCharacters(in: .whitespaces)
        guard files.indices.contains(row), !wanted.isEmpty else { NSSound.beep(); return }
        files[row] = wanted
        table.reloadData()
        save()
    }

    @objc func submit() {
        signup = ["name": name.stringValue, "city": city.stringValue, "newsletter": newsletter.state == .on]
        save()
    }

    @objc func saveAmount() { amount = amountField.stringValue; save() }
    @objc func archiveAll() { archived = true; save() }

    // MARK: Input log

    /// Called by DeskApplication for every event, before it is handled.
    func received(_ event: NSEvent) {
        let kinds: [NSEvent.EventType: String] = [.leftMouseDown: "leftDown", .leftMouseUp: "leftUp", .rightMouseDown: "rightDown", .keyDown: "keyDown"]
        guard let kind = kinds[event.type], let cg = event.cgEvent else { return }
        let tag = cg.getIntegerValueField(.eventSourceUserData)
        // "t" is when this app got it. The event's own timestamp is when it was made, which for a synthetic event
        // is before it was posted (the first rehearsal measured 0.1 ms "delivery" from it).
        var entry: [String: Any] = ["kind": kind, "t": ProcessInfo.processInfo.systemUptime, "made": event.timestamp,
                                    "x": cg.location.x, "y": cg.location.y, "tag": tag]
        if event.type == .keyDown {
            entry["key"] = Int(event.keyCode)
            // Who would get this key: a key sent to an app that is not active, or has no key window, is dropped.
            entry["flags"] = event.modifierFlags.intersection(.deviceIndependentFlagsMask).rawValue
            entry["active"] = NSApp.isActive
            entry["keyWindow"] = NSApp.keyWindow === window
            entry["first"] = window.firstResponder.map { String(describing: type(of: $0)) } ?? "none"
        }
        events.append(entry)
        if events.count > 100 { events.removeFirst(events.count - 100) }
    }

    /// The canvas circles in global top-left points, the space CGEvent uses; empty while the canvas is not on screen.
    func targets() -> [String: [Double]] {
        guard let canvas, canvas.window != nil, let primary = NSScreen.screens.first else { return [:] }
        var out: [String: [Double]] = [:]
        for (name, _, rect) in canvas.circles {
            let onScreen = canvas.window!.convertToScreen(canvas.convert(rect, to: nil))
            out[name] = [onScreen.minX, primary.frame.maxY - onScreen.maxY, onScreen.width, onScreen.height]
        }
        return out
    }

    // MARK: State

    func save() {
        let state: [String: Any] = ["drafts": drafts, "files": files, "note": note.string, "signup": signup ?? NSNull(),
                                    "canvasHit": canvasHit ?? NSNull(), "archived": archived, "amount": amount,
                                    "autoSync": autoSync.state == .on, "showBadges": badges.state == .on, "starred": starred, "raw": raw.text, "cardIn": cardIn, "hovered": hovered,
                                    "events": events, "targets": targets()]
        guard let statePath, let data = try? JSONSerialization.data(withJSONObject: state, options: [.sortedKeys]) else { return }
        let text = String(decoding: data, as: UTF8.self)
        guard text != lastWritten else { return }
        lastWritten = text
        try? data.write(to: URL(fileURLWithPath: statePath), options: .atomic)
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { files.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = NSTextField(labelWithString: files[row])
        cell.setAccessibilityLabel(files[row])
        return cell
    }

    // MARK: Layout helpers

    func stack(_ views: [NSView]) -> NSView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        let holder = NSView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(stack)
        NSLayoutConstraint.activate([stack.topAnchor.constraint(equalTo: holder.topAnchor),
                                     stack.leadingAnchor.constraint(equalTo: holder.leadingAnchor),
                                     stack.trailingAnchor.constraint(lessThanOrEqualTo: holder.trailingAnchor)])
        return holder
    }

    func labelled(_ title: String, _ field: NSTextField) -> NSView {
        field.setAccessibilityLabel(title)
        field.widthAnchor.constraint(equalToConstant: 320).isActive = true
        let row = NSStackView(views: [NSTextField(labelWithString: title), field])
        row.spacing = 8
        return row
    }

    func scrolled(_ text: NSTextView, height: CGFloat) -> NSView {
        let scroll = NSScrollView()
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.frame = NSRect(x: 0, y: 0, width: 520, height: height)
        scroll.documentView = text
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.widthAnchor.constraint(equalToConstant: 540).isActive = true
        scroll.heightAnchor.constraint(equalToConstant: height).isActive = true
        return scroll
    }

    func button(_ title: String, _ action: Selector) -> NSButton {
        NSButton(title: title, target: self, action: action)
    }
}

/// A text field that takes typed keys and pasting but refuses a value set through Accessibility, as many web
/// and custom fields do: the test for ui_type's keystroke and paste fallbacks.
@MainActor
final class RawField: NSView, @MainActor NSTextInputClient {
    var text = "" { didSet { needsDisplay = true; onChange?() } }
    var onChange: (() -> Void)?
    override init(frame: NSRect) {
        super.init(frame: frame)
        widthAnchor.constraint(equalToConstant: 520).isActive = true
        heightAnchor.constraint(equalToConstant: 120).isActive = true
    }
    convenience init() { self.init(frame: .zero) }
    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool { needsDisplay = true; return true }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .textField }
    override func accessibilityLabel() -> String? { "Raw text" }
    override func accessibilityValue() -> Any? { text }
    override func isAccessibilityFocused() -> Bool { window?.firstResponder === self }
    override func setAccessibilityFocused(_ focused: Bool) { if focused { window?.makeFirstResponder(self) } }
    override func setAccessibilityValue(_ value: Any?) {}   // refused on purpose
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self) }
    override func keyDown(with event: NSEvent) { interpretKeyEvents([event]) }
    @objc func paste(_ sender: Any?) { if let pasted = NSPasteboard.general.string(forType: .string) { text += pasted } }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill(); bounds.fill()
        NSColor.separatorColor.setStroke(); NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5)).stroke()
        (String(text.suffix(300)) as NSString).draw(in: bounds.insetBy(dx: 6, dy: 6), withAttributes: [.font: NSFont.systemFont(ofSize: 13)])
    }
    // NSTextInputClient: typed text arrives here, emoji and Devanagari included.
    func insertText(_ string: Any, replacementRange: NSRange) { text += (string as? String) ?? (string as? NSAttributedString)?.string ?? "" }
    override func doCommand(by selector: Selector) {}
    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {}
    func unmarkText() {}
    func selectedRange() -> NSRange { NSRange(location: (text as NSString).length, length: 0) }
    func markedRange() -> NSRange { NSRange(location: NSNotFound, length: 0) }
    func hasMarkedText() -> Bool { false }
    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect { window?.convertToScreen(convert(bounds, to: nil)) ?? .zero }
    func characterIndex(for point: NSPoint) -> Int { 0 }
}

/// A card that moves only by dragging it onto the Done column, and a Help spot that notices the pointer resting on
/// it: the tests for ui_drag and ui_hover. Both are listed through Accessibility, with frames, and neither can be
/// pressed.
@MainActor
final class Board: NSView {
    let onDrop: (String) -> Void
    let onHover: () -> Void
    var card = NSRect(x: 30, y: 150, width: 120, height: 44)
    let todo = NSRect(x: 20, y: 20, width: 160, height: 200)
    let done = NSRect(x: 360, y: 20, width: 180, height: 200)
    let help = NSRect(x: 230, y: 180, width: 80, height: 30)
    var dragging: NSPoint?

    init(onDrop: @escaping (String) -> Void, onHover: @escaping () -> Void) {
        self.onDrop = onDrop; self.onHover = onHover
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { false }
    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: help, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { onHover() }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill(); bounds.fill()
        for (rect, title) in [(todo, "To do"), (done, "Done")] {
            NSColor.quaternaryLabelColor.setFill(); NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8).fill()
            (title as NSString).draw(at: NSPoint(x: rect.minX + 10, y: rect.maxY - 22), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 13)])
        }
        NSColor.systemTeal.setFill(); NSBezierPath(roundedRect: card, xRadius: 6, yRadius: 6).fill()
        ("Card" as NSString).draw(at: NSPoint(x: card.minX + 42, y: card.minY + 13), withAttributes: [.font: NSFont.systemFont(ofSize: 13)])
        ("Help" as NSString).draw(at: NSPoint(x: help.minX + 24, y: help.minY + 7), withAttributes: [.font: NSFont.systemFont(ofSize: 12)])
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        dragging = card.contains(point) ? NSPoint(x: point.x - card.minX, y: point.y - card.minY) : nil
    }
    override func mouseDragged(with event: NSEvent) {
        guard let grip = dragging else { return }
        let point = convert(event.locationInWindow, from: nil)
        card.origin = NSPoint(x: point.x - grip.x, y: point.y - grip.y)
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        guard dragging != nil else { return }
        dragging = nil
        let center = NSPoint(x: card.midX, y: card.midY)
        onDrop(done.contains(center) ? "done" : todo.contains(center) ? "todo" : "nowhere")
    }

    // Accessibility: the card, the two columns and the Help spot, with their frames; no press anywhere.
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { "Board" }
    override func accessibilityChildren() -> [Any]? { items }
    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        // Screen point to the item under it, so a hit test lands on the card, not the whole board.
        items.first { NSPointInRect(point, $0.accessibilityFrame()) } ?? self
    }
    private lazy var items: [NSAccessibilityElement] = makeItems()
    private func makeItems() -> [NSAccessibilityElement] {
        [element("Card", .button, card), element("To do", .group, todo), element("Done", .group, done), element("Help", .button, help)]
    }
    private func element(_ label: String, _ role: NSAccessibility.Role, _ rect: NSRect) -> NSAccessibilityElement {
        BoardItem(label: label, role: role, rect: rect, view: self)
    }
}

/// One thing on the board as Accessibility sees it: its name, role and place on screen, answered directly.
@MainActor
final class BoardItem: NSAccessibilityElement {
    let label: String, role: NSAccessibility.Role, rect: NSRect
    weak var view: NSView?
    init(label: String, role: NSAccessibility.Role, rect: NSRect, view: NSView) {
        self.label = label; self.role = role; self.rect = rect; self.view = view
        super.init()
    }
    override func accessibilityLabel() -> String? { label }
    override func accessibilityTitle() -> String? { label }
    override func accessibilityRole() -> NSAccessibility.Role? { role }
    override func accessibilityParent() -> Any? { view }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityFrame() -> NSRect {
        guard let view, let window = view.window else { return .zero }
        return window.convertToScreen(view.convert(rect, to: nil))
    }
}

/// A button Accessibility can see but not press (no press action), as some custom controls are: only a real
/// click works. The test for ui_click's pointer fallback.
@MainActor
final class StarButton: NSView {
    let onClick: () -> Void
    init(onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init(frame: .zero)
        widthAnchor.constraint(equalToConstant: 70).isActive = true
        heightAnchor.constraint(equalToConstant: 24).isActive = true
    }
    required init?(coder: NSCoder) { nil }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { "Star" }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemYellow.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        ("Star" as NSString).draw(at: NSPoint(x: 20, y: 4), withAttributes: [.font: NSFont.systemFont(ofSize: 13)])
    }
    override func mouseDown(with event: NSEvent) { onClick() }
}

/// Two circles drawn by hand: nothing here is in the Accessibility tree, as in a canvas app.
@MainActor
final class Canvas: NSView {
    let onHit: (String) -> Void
    let circles: [(String, NSColor, NSRect)] = [("blue", .systemBlue, NSRect(x: 80, y: 60, width: 110, height: 110)),
                                                ("red", .systemRed, NSRect(x: 340, y: 70, width: 110, height: 110))]
    init(onHit: @escaping (String) -> Void) { self.onHit = onHit; super.init(frame: .zero) }
    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        for (_, color, rect) in circles { color.setFill(); NSBezierPath(ovalIn: rect).fill() }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let hit = circles.first(where: { NSBezierPath(ovalIn: $0.2).contains(point) }) { onHit(hit.0) }
    }
}

let arguments = CommandLine.arguments
func option(_ name: String) -> String? { arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil } }

/// Sees every event first, so the input log has the moment the app received it.
final class DeskApplication: NSApplication {
    override func sendEvent(_ event: NSEvent) {
        MainActor.assumeIsolated { (delegate as? Desk)?.received(event) }
        super.sendEvent(event)
    }
}

let app = DeskApplication.shared
app.setActivationPolicy(.regular)
let desk = Desk(statePath: option("--state"), startTab: option("--tab"))
app.delegate = desk
app.run()
