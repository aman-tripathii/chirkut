import Foundation
import CoreGraphics
import Testing
@testable import Assistant

/// Step D's pure rules: strict re-identification, refs, key combinations, and refusing before
/// the user is asked.
@Suite("Accessibility actions")
@MainActor
struct UIToolsTests {
    private func id(_ role: String, _ label: String, subrole: String = "", identifier: String = "") -> UIIdentity {
        UIIdentity(role: role, subrole: subrole, label: label, identifier: identifier)
    }

    private func entries(_ identities: [UIIdentity]) -> [UIEntry] {
        UIMatching.entries(identities, values: identities.map { _ in nil }, enabled: identities.map { _ in true })
    }

    @Test("An element is found again by identity even when others moved around it")
    func resolvesByIdentity() {
        let send = id("AXButton", "Send")
        let snapshot = entries([id("AXTextField", "To:"), send])
        let later = [id("AXButton", "Attach"), id("AXTextField", "To:"), id("AXButton", "Cancel"), send]
        #expect(UIMatching.resolve(snapshot[1], in: later) == .found(3))
    }

    @Test("The first click on a close or minimize button is refused and names the control above it; the second goes through")
    func windowButtons() {
        let store = UISnapshotStore()
        let listed = entries([id("AXTextField", "Name"), id("AXButton", "Submit"), id("AXButton", "", subrole: "AXCloseButton"),
                              id("AXButton", "", subrole: "AXZoomButton"), id("AXButton", "", subrole: "AXMinimizeButton")])
        let first = store.save(pid: 1, appName: "Suite Desk", entries: listed)
        let tool = UIClickTool(store: store, log: AssistantUndoLog())
        let refused = tool.precheck(["ref": "\(first.id):e3"])
        #expect(refused?.contains("closes the whole Suite Desk window") == true)
        #expect(refused?.contains("the button \u{201C}Submit\u{201D}, its ref is \(first.id):e2") == true)
        #expect(tool.precheck(["ref": "\(first.id):e3"]) == nil)
        #expect(tool.precheck(["ref": "\(first.id):e5"])?.contains("minimizes") == true)
        #expect(tool.precheck(["ref": "\(first.id):e2"]) == nil)
        #expect(tool.precheck(["ref": "\(first.id):e4"]) == nil)
        // A new snapshot asks again.
        let second = store.save(pid: 1, appName: "Suite Desk", entries: listed)
        #expect(tool.precheck(["ref": "\(second.id):e3"]) != nil)
    }

    @Test("Lookalikes resolve by order only while their count is unchanged")
    func lookalikes() {
        let row = id("AXRow", "")
        let snapshot = entries([row, row, row])
        #expect(snapshot.map(\.occurrence) == [0, 1, 2])
        #expect(UIMatching.resolve(snapshot[1], in: [id("AXButton", "x"), row, row, row]) == .found(2))
        #expect(UIMatching.resolve(snapshot[1], in: [row, row]) == .changed)
        #expect(UIMatching.resolve(snapshot[1], in: [row, row, row, row]) == .changed)
    }

    @Test("A changed value never counts, a changed name makes the ref stale")
    func staleness() {
        let snapshot = UIMatching.entries([id("AXTextField", "Subject")], values: ["old"], enabled: [true])
        #expect(UIMatching.resolve(snapshot[0], in: [id("AXTextField", "Subject")]) == .found(0))
        #expect(UIMatching.resolve(snapshot[0], in: [id("AXTextField", "Title")]) == .stale)
        #expect(UIMatching.resolve(snapshot[0], in: [id("AXTextField", "Subject", identifier: "x")]) == .stale)
    }

    @Test("Refs are read where they appear, and never made up from a label")
    func refs() {
        #expect(UIRef("s7k2:e3") == UIRef(snapshot: "s7k2", index: 3))
        #expect(UIRef(" s7k2:e12 ")?.index == 12)
        #expect(UIRef("e3") == nil)
        #expect(UIRef("s7k2:3") == nil)
        #expect(UIRef("s7k2:e0") == nil)
        // The whole snapshot line copied as the ref still names the element; a label alone does not.
        #expect(UIRef("stvf:e2 tab \u{201C}Files\u{201D}") == UIRef(snapshot: "stvf", index: 2))
        #expect(UIRef("the field sjnj:e17") == UIRef(snapshot: "sjnj", index: 17))
        #expect(UIRef("text field \u{201C}Name\u{201D}") == nil)
        #expect(UIRef("s7k2:e3:x") == UIRef(snapshot: "s7k2", index: 3))
    }

    @Test("Refs from an older snapshot are refused")
    func olderSnapshot() {
        let store = UISnapshotStore()
        let first = store.save(pid: 1, appName: "Mail", entries: entries([id("AXButton", "Send")]))
        guard case .success = store.entry("\(first.id):e1") else { Issue.record("current ref refused"); return }
        var second = store.save(pid: 1, appName: "Mail", entries: entries([id("AXButton", "Send")]))
        while second.id == first.id { second = store.save(pid: 1, appName: "Mail", entries: entries([id("AXButton", "Send")])) }
        guard case .failure = store.entry("\(first.id):e1") else { Issue.record("old ref accepted"); return }
        guard case .failure = store.entry("\(second.id):e2") else { Issue.record("out-of-range ref accepted"); return }
        #expect(store.describe("\(second.id):e1") == "the button \u{201C}Send\u{201D} in Mail")
    }

    @Test("Password fields are never interactive")
    func secure() {
        #expect(UIRoles.isSecure(role: "AXSecureTextField", subrole: ""))
        #expect(UIRoles.isSecure(role: "AXTextField", subrole: "AXSecureTextField"))
        #expect(!UIRoles.interactive.contains("AXSecureTextField"))
        #expect(!UIRoles.textRoles.contains("AXSecureTextField"))
        // AppKit's tab buttons read as tabs; other radio buttons stay radio buttons.
        #expect(UIRoles.name(role: "AXRadioButton", subrole: "AXTabButton") == "tab")
        #expect(UIRoles.name(role: "AXRadioButton", subrole: "") == "radio button")
        // A column header is not a button to press for a name; the window's own buttons say what they do.
        #expect(UIRoles.name(role: "AXButton", subrole: "AXSortButton") == "column header")
        #expect(UIRoles.name(role: "AXButton", subrole: "AXCloseButton") == "close button")
        #expect(UIRoles.name(role: "AXButton", subrole: "") == "button")

        // Off screen: no size, or wholly outside the window. Unknown frames are never called off screen.
        let window = CGRect(x: 100, y: 100, width: 400, height: 300)
        #expect(!UIMatching.isOffScreen(CGRect(x: 120, y: 120, width: 60, height: 20), in: window))
        #expect(!UIMatching.isOffScreen(CGRect(x: 480, y: 380, width: 60, height: 40), in: window))   // partly inside
        #expect(UIMatching.isOffScreen(CGRect(x: 120, y: 900, width: 60, height: 20), in: window))    // scrolled far down
        #expect(UIMatching.isOffScreen(CGRect(x: 120, y: 120, width: 0, height: 0), in: window))
        #expect(!UIMatching.isOffScreen(nil, in: window) && !UIMatching.isOffScreen(CGRect(x: 0, y: 0, width: 5, height: 5), in: nil))

        // Frames ride along with the entries, by position; a walk without them leaves them unknown.
        let identity = UIIdentity(role: "AXButton", subrole: "", label: "Send", identifier: "")
        let framed = UIMatching.entries([identity, identity], values: [nil, nil], enabled: [true, true], frames: [CGRect(x: 1, y: 2, width: 3, height: 4), nil])
        #expect(framed[0].frame == CGRect(x: 1, y: 2, width: 3, height: 4) && framed[1].frame == nil)
        #expect(UIMatching.entries([identity], values: [nil], enabled: [true]).first?.frame == nil)
    }

    @Test("Key combinations parse with aliases, in any order")
    func combos() {
        #expect(KeyCombo("cmd+shift+s") == KeyCombo("Shift+Command+S"))
        #expect(KeyCombo("enter")?.key == "return")
        #expect(KeyCombo("⌘+⇧+n")?.symbol == "⇧⌘N")
        #expect(KeyCombo("cmd+s+t") == nil)
        #expect(KeyCombo("cmd+") == nil)
        #expect(KeyCombo("hyper+s") == nil)
        #expect(KeyCombo("f5")?.symbol == "F5")
    }

    @Test("Quit, log-out and force-quit shortcuts are blocked, with extra modifiers too")
    func blocked() {
        for text in ["cmd+q", "command+Q", "cmd+shift+q", "cmd+alt+shift+q", "option+cmd+escape", "ctrl+cmd+q", "cmd+shift+backspace"] {
            #expect(KeyCombo(text)?.isBlocked == true, "\(text)")
        }
        for text in ["cmd+s", "q", "shift+q", "esc", "cmd+w", "ctrl+q"] {
            #expect(KeyCombo(text)?.isBlocked == false, "\(text)")
        }
    }

    @Test("A blocked shortcut is refused before any approval card")
    func refusedBeforeAsking() async {
        var asked = 0
        let runner = AgentRunner(backend: ScriptedBackend([]), tools: [UIKeysTool(log: AssistantUndoLog())])
        runner.approve = { _, _ in asked += 1; return true }
        let blocked = await runner.execute(ToolCall(id: "a", name: "ui_press_keys", arguments: #"{"keys":"cmd+q","app":"Finder"}"#))
        let unknown = await runner.execute(ToolCall(id: "b", name: "ui_press_keys", arguments: #"{"keys":"cmd+banana","app":"Finder"}"#))
        #expect(blocked.isError && blocked.content.contains("never presses"))
        #expect(unknown.isError)
        #expect(asked == 0)
    }

    @Test("A stale ref is refused before any approval card")
    func staleRefBeforeAsking() async {
        var asked = 0
        let store = UISnapshotStore()
        let runner = AgentRunner(backend: ScriptedBackend([]), tools: [UIClickTool(store: store, log: AssistantUndoLog())])
        runner.approve = { _, _ in asked += 1; return true }
        let result = await runner.execute(ToolCall(id: "a", name: "ui_click", arguments: #"{"ref":"sabc:e1"}"#))
        #expect(result.isError && result.content.contains("older snapshot"))
        #expect(asked == 0)
    }

    @Test("ui_type refuses a ref that is not a text field before asking")
    func typeNeedsTextField() {
        let store = UISnapshotStore()
        let snapshot = store.save(pid: 1, appName: "Mail", entries: entries([id("AXButton", "Send"), id("AXTextField", "To:")]))
        let tool = UITypeTool(store: store, log: AssistantUndoLog())
        #expect(tool.precheck(["ref": "\(snapshot.id):e1", "text": "x"])?.contains("not a text field") == true)
        #expect(tool.precheck(["ref": "\(snapshot.id):e2", "text": "x"]) == nil)
    }

    @Test("The permission is named as this macOS names it: the list was split in 27.3")
    func permissionList() {
        func split(_ major: Int, _ minor: Int) -> Bool { AccessibilityAccess.hasSplitList(OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0)) }
        #expect(!split(26, 4) && !split(27, 2))
        #expect(split(27, 3) && split(28, 0))
        #expect(AccessibilityAccess.listName(split: false) == "Accessibility")
        #expect(AccessibilityAccess.howToAllow(split: true).contains("System & App Protection Override"))
        for split in [true, false] { #expect(AccessibilityAccess.howToAllow(split: split).contains("add it again")) }
        #expect(AccessibilityAccess.notAllowed("Notes").contains("add Notes"))
        // The per-app check exists exactly on the versions with the split list.
        for name in ["kAXTrustedCheckTargetAllApplications", "kAXTrustedCheckOptionTargetBundleIdentifier"] {
            #expect((AccessibilityAccess.constant(name) != nil) == AccessibilityAccess.hasSplitList())
        }
    }
}
