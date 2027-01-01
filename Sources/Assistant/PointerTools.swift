import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Real pointer clicks, for what Accessibility cannot press: custom controls with no press action, and apps
/// that expose no buttons at all (found by their text). Accessibility stays first; this is the fallback. Every
/// click is tagged as Chirkut's, asks the arbiter (the person's input stops it), brings the app forward, and
/// first checks that nothing covers the point: not another app's window, not Chirkut's own character.
@MainActor
enum Pointer {
    /// Clicks the middle of `frame` (global top-left points) in the app. With `expected`, the point must land on
    /// that element or inside it.
    static func click(_ frame: CGRect, pid: pid_t, expected: AXUIElement?, poster: InputPoster) async throws -> CGPoint {
        try InputArbiter.shared.mayPost()
        let point = CGPoint(x: frame.midX, y: frame.midY)
        try await bringForward(pid)
        try check(point, pid: pid, expected: expected)
        try poster.post(.click(point), to: .session)
        return point
    }

    /// Refuses a point that would land somewhere else.
    static func check(_ point: CGPoint, pid: pid_t, expected: AXUIElement?) throws {
        var hit: AXUIElement?
        let result = AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit)
        guard result == .success, let hit else { throw ToolFailure("Nothing Chirkut can check is at that point, so it did not click.") }
        var owner: pid_t = 0
        AXUIElementGetPid(hit, &owner)
        if owner == ProcessInfo.processInfo.processIdentifier { throw ToolFailure("Chirkut's own window covers that spot, so it did not click.") }
        guard owner == pid else { throw ToolFailure("Another window covers that spot, so Chirkut did not click.") }
        guard let expected else { return }
        // The hit is the element, inside it, or a container that answers for it (a list, a custom view with
        // children of its own): the point is inside the element's frame either way.
        if chain(from: hit).contains(where: { CFEqual($0, expected) }) || chain(from: expected).contains(where: { CFEqual($0, hit) }) { return }
        throw ToolFailure("Something else is at that element's place on screen, so Chirkut did not click.")
    }

    /// The element and its parents, up to 12.
    static func chain(from element: AXUIElement) -> [AXUIElement] {
        var out: [AXUIElement] = [], current: AXUIElement? = element
        while let next = current, out.count < 12 { out.append(next); current = AX.element(next, kAXParentAttribute) }
        return out
    }

    /// Drags from one point to another: press, eight steps, release, with pauses an app can follow.
    static func drag(from start: CGPoint, to end: CGPoint, pid: pid_t, expected: AXUIElement?, poster: InputPoster) async throws {
        try InputArbiter.shared.mayPost()
        try await bringForward(pid)
        try check(start, pid: pid, expected: expected)
        try poster.post(.press(start), to: .session)
        try await Task.sleep(for: .milliseconds(80))
        for step in 1...8 {
            let t = CGFloat(step) / 8
            try poster.post(.dragTo(CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)), to: .session)
            try await Task.sleep(for: .milliseconds(25))
        }
        try await Task.sleep(for: .milliseconds(60))
        try poster.post(.release(end), to: .session)
    }

    static func bringForward(_ pid: pid_t) async throws {
        if let app = NSRunningApplication(processIdentifier: pid), NSWorkspace.shared.frontmostApplication?.processIdentifier != pid {
            NSApp.yieldActivation(to: app)
            app.activate()
            try await Task.sleep(for: .milliseconds(300))
        }
    }

    /// Any element in the app's window with this label (any role, groups and lists included) and a frame: drop
    /// targets are often not interactive controls, so the snapshot does not list them.
    static func labelled(_ label: String, in pid: pid_t) -> (AXUIElement, CGRect)? {
        guard let window = AX.window(of: pid) else { return nil }
        let wanted = label.lowercased().trimmingCharacters(in: .whitespaces)
        var found: (AXUIElement, CGRect)?, budget = 3000
        func visit(_ element: AXUIElement, depth: Int) {
            guard found == nil, depth < 24, budget > 0 else { return }
            budget -= 1
            let name = UIWalk.label(element, role: AX.string(element, kAXRoleAttribute) ?? "").lowercased()
            if name == wanted, let frame = AX.frame(element), frame.width >= 2, frame.height >= 2 { found = (element, frame); return }
            for child in AX.children(element) { visit(child, depth: depth + 1) }
        }
        visit(window, depth: 0)
        return found
    }
}

extension ScreenText {
    /// The line to click for `query`: an exact line first, then a line containing it, narrowed to where the words
    /// sit in it (by their share of the line's characters). Refuses when the text appears in several places.
    static func target(_ query: String, in lines: [Line]) -> Result<(frame: CGRect, text: String), ToolFailure> {
        func clean(_ text: String) -> String { text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        let wanted = clean(query)
        guard !wanted.isEmpty else { return .failure(ToolFailure("Say which text to click.")) }
        let exact = lines.filter { clean($0.text) == wanted }
        let pool = exact.isEmpty ? lines.filter { clean($0.text).contains(wanted) } : exact
        guard let first = pool.first else {
            let seen = lines.prefix(25).map(\.text).joined(separator: " | ")
            return .failure(ToolFailure("\u{201C}\(query)\u{201D} is not visible in the window. Text seen: \(seen)"))
        }
        guard pool.count == 1 else {
            return .failure(ToolFailure("\u{201C}\(query)\u{201D} appears \(pool.count) times: " + pool.prefix(5).map(\.text).joined(separator: " | ") + ". Use more of the text around it."))
        }
        let line = clean(first.text)
        guard !exact.contains(first), let range = line.range(of: wanted) else { return .success((first.frame, first.text)) }
        let total = Double(max(line.count, 1))
        let start = Double(line.distance(from: line.startIndex, to: range.lowerBound)) / total
        let share = Double(wanted.count) / total
        let frame = CGRect(x: first.frame.minX + first.frame.width * start, y: first.frame.minY,
                           width: max(first.frame.width * share, 4), height: first.frame.height)
        return .success((frame, first.text))
    }
}

@MainActor
final class ClickTextTool: AgentTool {
    let spec = ToolSpec(name: "click_text",
                        description: "Clicks visible text in an app's window, found by on-device OCR, with a real pointer click. For apps whose buttons ui_snapshot cannot see. Needs Screen Recording.",
                        parameters: [ToolParameter("text", .string, "The text as it appears on screen, like Save Draft"),
                                     ToolParameter("app", .string, "An open app's name; leave out for the app the user is in", required: false)],
                        effect: .action)
    let log: AssistantUndoLog
    let poster: InputPoster
    init(log: AssistantUndoLog, poster: InputPoster = ArbitratedPoster()) { self.log = log; self.poster = poster }

    func precheck(_ arguments: [String: Any]) -> String? {
        if (arguments["text"] as? String ?? "").trimmingCharacters(in: .whitespaces).isEmpty { return "Say which text to click." }
        do { _ = try TargetApp.named(arguments["app"] as? String) } catch { return (error as? ToolFailure)?.message }
        return nil
    }

    func summary(_ arguments: [String: Any]) -> String {
        let app = (try? TargetApp.named(arguments["app"] as? String))?.localizedName ?? "the front app"
        return "Click \u{201C}\(arguments["text"] as? String ?? "")\u{201D} in \(app)"
    }

    func run(_ arguments: [String: Any]) async throws -> String {
        try AccessibilityAccess.require()
        let access = ScreenAccess.check()
        guard access == .allowed || access == .refused else { throw ToolFailure(ScreenAccess.problem(access) ?? "Chirkut cannot see the screen.") }
        try InputArbiter.shared.mayPost()
        let query = arguments["text"] as? String ?? ""
        let app = try TargetApp.named(arguments["app"] as? String)
        try AccessibilityAccess.require(app)
        guard let window = ScreenFeed.frontWindow(of: app.processIdentifier) else { throw ToolFailure("\(app.localizedName ?? "That app") has no window open.") }
        let capture = try await ScreenFeed.capture(window: window.id, frame: window.frame)
        let lines = try await ScreenText.recognize(capture.image, in: capture.frame, accurate: true)
        let (frame, text) = try ScreenText.target(query, in: lines).get()
        let closed = { (AX.window(of: app.processIdentifier).map { UIWalk(window: $0).seen } ?? []).filter { $0.kind == "tab" && $0.value != "on" }.map(\.label) }
        // The same words in a window that looks exactly as it did when clicking them did nothing: not clicked again.
        // Told only in words not to, Gemma still clicked one message up to 10 times (iMac, 2027-01-01).
        if let useless, useless.text == text, useless.pid == app.processIdentifier, ScreenFeed.isSame(useless.picture, capture.image) {
            return "Not clicked: you clicked \u{201C}\(text)\u{201D} before and nothing happened. " + Self.outcome(change: nil, isSame: true, closedTabs: closed())
        }
        try await ActionStage.preview(frame, "Click \u{201C}\(text.prefix(40))\u{201D}")
        // The window as it is with the app already in front: coming forward redraws it, and that is not the click's doing.
        try await Pointer.bringForward(app.processIdentifier)
        let before = AX.window(of: app.processIdentifier).map { UIWalk(window: $0).seen } ?? []
        let picture = try? await ScreenFeed.capture(window: window.id, frame: window.frame)
        let point = try await Pointer.click(frame, pid: app.processIdentifier, expected: nil, poster: poster)
        log.record("clicked \u{201C}\(text)\u{201D} in \(app.localizedName ?? "an app")", undo: nil)
        let change = await UIWalk.change(in: app.processIdentifier, since: before)
        var same = false
        if change == nil, ScreenFeed.frontWindow(of: app.processIdentifier)?.id == window.id, let picture,
           let after = try? await ScreenFeed.capture(window: window.id, frame: window.frame) {
            same = ScreenFeed.isSame(picture.image, after.image)
            useless = same ? (text, app.processIdentifier, after.image) : nil
        }
        ActionStage.done(change != nil ? true : same ? false : nil)
        let clicked = "Clicked \u{201C}\(text)\u{201D} in \(app.localizedName ?? "the app") at \(Int(point.x)), \(Int(point.y)). "
        return clicked + Self.outcome(change: change, isSame: same, closedTabs: before.filter { $0.kind == "tab" && $0.value != "on" }.map(\.label))
    }

    /// The last words whose click did nothing, and how the window looked.
    private var useless: (text: String, pid: pid_t, picture: CGImage)?

    /// The opening of the text for a click that did nothing; JobView looks for it.
    nonisolated static let nothingChanged = "Nothing in the window changed"

    /// What the click did. It used to say only "Clicked", even for a line of plain text: Gemma took a message in a list
    /// for opened, clicked it up to 7 times looking for a Reply button and never went to the Mail tab, 15 runs in 15
    /// of the reply job (iMac, 2026-12-29 to 31). `isSame`: not one pixel changed, so it is safe to say it did nothing.
    nonisolated static func outcome(change: String?, isSame: Bool, closedTabs: [String]) -> String {
        if let change { return change + " Take a new ui_snapshot for refs." }
        guard isSame else { return "Take a ui_snapshot or read the screen to see the result." }
        let tabs = closedTabs.filter { !$0.isEmpty }.prefix(12).map { "\u{201C}\($0)\u{201D}" }.joined(separator: ", ")
        return nothingChanged + ": this is plain text, not a button or a link, and you can already read all of it. Do not click it again. "
            + "If the task needs a form or a button that is not here, it is somewhere else: "
            + (tabs.isEmpty ? "look in ui_menus." : "open the tab that fits (\(tabs)) with ui_click, or look in ui_menus.")
    }
}

/// Development: the two pointer paths through the real tools, on Suite Desk (Sources/Chirkut, CHIRKUT_POINTER_CHECK).
public enum PointerCheck {
    @MainActor
    public static func run(app name: String) async -> [String] {
        let store = UISnapshotStore(), log = AssistantUndoLog()
        var out: [String] = []
        do {
            _ = try await UISnapshotTool(store: store).run(["app": name])
            guard let snapshot = store.current, let index = snapshot.entries.firstIndex(where: { $0.identity.label == "Star" }) else {
                return ["The Star control was not in the snapshot."]
            }
            let ref = "\(snapshot.id):e\(index + 1)"
            out.append("ui_click Star: " + (try await UIClickTool(store: store, log: log).run(["ref": ref])))
        } catch { out.append("ui_click Star failed: \(error)") }
        try? await Task.sleep(for: .milliseconds(500))
        do { out.append("click_text Save Draft: " + (try await ClickTextTool(log: log).run(["text": "Save Draft", "app": name]))) }
        catch { out.append("click_text failed: \(error)") }
        return out
    }
}

@MainActor
final class DragTool: AgentTool {
    let spec = ToolSpec(name: "ui_drag",
                        description: "Drags an element from ui_snapshot onto another (a card onto a column, a file onto a folder) with a real pointer drag. The target is a ref, or the name of an area such as a column or list.",
                        parameters: [ToolParameter("from", .string, "The ref of what to drag"),
                                     ToolParameter("to", .string, "The ref, or the name, of where to drop it")],
                        effect: .action)
    let store: UISnapshotStore
    let log: AssistantUndoLog
    let poster: InputPoster
    init(store: UISnapshotStore, log: AssistantUndoLog, poster: InputPoster = ArbitratedPoster()) { self.store = store; self.log = log; self.poster = poster }

    func precheck(_ arguments: [String: Any]) -> String? {
        if case .failure(let failure) = store.entry(arguments["from"] as? String) { return failure.message }
        if (arguments["to"] as? String ?? "").isEmpty { return "Say where to drop it." }
        return nil
    }

    func summary(_ arguments: [String: Any]) -> String {
        let to = arguments["to"] as? String ?? ""
        let target = UIRef(to) != nil ? store.describe(to) : "\u{201C}\(to)\u{201D}"
        return "Drag \(store.describe(arguments["from"] as? String)) onto \(target)"
    }

    func run(_ arguments: [String: Any]) async throws -> String {
        try AccessibilityAccess.require()
        let (snapshot, entry, element) = try store.live(arguments["from"] as? String)
        guard let from = AX.frame(element), from.width >= 2 else { throw ToolFailure("That \(entry.kind) has no place on screen to drag from.") }
        let to = arguments["to"] as? String ?? ""
        let target: CGRect
        if UIRef(to) != nil {
            let (_, _, drop) = try store.live(to)
            guard let frame = AX.frame(drop) else { throw ToolFailure("The drop target has no place on screen.") }
            target = frame
        } else if let (_, frame) = Pointer.labelled(to, in: snapshot.pid) {
            target = frame
        } else {
            throw ToolFailure("No \u{201C}\(to)\u{201D} in \(snapshot.appName)'s window to drop onto.")
        }
        try await ActionStage.preview(from, "Drag " + UIClickTool.named(entry) + " onto \(to.prefix(30))")
        try await Pointer.drag(from: CGPoint(x: from.midX, y: from.midY), to: CGPoint(x: target.midX, y: target.midY),
                               pid: snapshot.pid, expected: element, poster: poster)
        log.record("dragged \(store.describe(arguments["from"] as? String)) onto \(to)", undo: nil)
        ActionStage.done(nil)
        return "Dragged the \(entry.kind)\(entry.identity.label.isEmpty ? "" : " \u{201C}\(entry.identity.label)\u{201D}") onto \(to) in \(snapshot.appName). Take a new ui_snapshot to see the result."
    }
}

@MainActor
final class HoverTool: AgentTool {
    let spec = ToolSpec(name: "ui_hover",
                        description: "Rests the pointer on an element from ui_snapshot, for menus and tips that appear on hover.",
                        parameters: [ToolParameter("ref", .string, "The ref from ui_snapshot")], effect: .action)
    let store: UISnapshotStore
    let poster: InputPoster
    init(store: UISnapshotStore, poster: InputPoster = ArbitratedPoster()) { self.store = store; self.poster = poster }

    func precheck(_ arguments: [String: Any]) -> String? {
        if case .failure(let failure) = store.entry(arguments["ref"] as? String) { return failure.message }
        return nil
    }

    func summary(_ arguments: [String: Any]) -> String { "Move the pointer onto \(store.describe(arguments["ref"] as? String))" }

    func run(_ arguments: [String: Any]) async throws -> String {
        try AccessibilityAccess.require()
        try InputArbiter.shared.mayPost()
        let (snapshot, entry, element) = try store.live(arguments["ref"] as? String)
        guard let frame = AX.frame(element), frame.width >= 2 else { throw ToolFailure("That \(entry.kind) has no place on screen.") }
        try await ActionStage.preview(frame, "Point at " + UIClickTool.named(entry))
        try await Pointer.bringForward(snapshot.pid)
        let point = CGPoint(x: frame.midX, y: frame.midY)
        try Pointer.check(point, pid: snapshot.pid, expected: element)
        try poster.post(.move(point), to: .session)
        try await Task.sleep(for: .milliseconds(600))
        ActionStage.done(nil)
        return "The pointer rests on the \(entry.kind)\(entry.identity.label.isEmpty ? "" : " \u{201C}\(entry.identity.label)\u{201D}"). Take a new ui_snapshot to see what appeared."
    }
}

/// Development: ui_drag and ui_hover through the real tools on Suite Desk's Board tab (CHIRKUT_DRAG_CHECK).
public enum DragCheck {
    @MainActor
    public static func run(app name: String) async -> [String] {
        let store = UISnapshotStore(), log = AssistantUndoLog()
        var out: [String] = []
        do {
            _ = try await UISnapshotTool(store: store).run(["app": name])
            guard let snapshot = store.current else { return ["No snapshot."] }
            func ref(_ label: String) -> String? { snapshot.entries.firstIndex { $0.identity.label == label }.map { "\(snapshot.id):e\($0 + 1)" } }
            guard let card = ref("Card"), let help = ref("Help") else { return ["Card or Help missing from the snapshot: " + snapshot.entries.map(\.identity.label).joined(separator: ", ")] }
            out.append("ui_drag Card onto Done: " + (try await DragTool(store: store, log: log).run(["from": card, "to": "Done"])))
            try? await Task.sleep(for: .milliseconds(500))
            _ = try await UISnapshotTool(store: store).run(["app": name])
            guard let again = store.current, let index = again.entries.firstIndex(where: { $0.identity.label == "Help" }) else { return out + ["Help missing after the drag."] }
            _ = help
            out.append("ui_hover Help: " + (try await HoverTool(store: store).run(["ref": "\(again.id):e\(index + 1)"])))
        } catch { out.append("failed: \(error)") }
        return out
    }
}

/// Development: runs UI tool calls from a list against an app and reports each result, for finding which step
/// of a failed task went wrong (CHIRKUT_TOOL_SCRIPT). A ref may be written "@Label": the latest snapshot's
/// element with that label.
public enum ToolScript {
    @MainActor
    public static func run(_ steps: [[String: Any]]) async -> [String] {
        let log = AssistantUndoLog()
        let tools = UITools.all(log: log, vision: true)
        let store = (tools.first { $0 is UISnapshotTool } as? UISnapshotTool)?.store
        var out: [String] = []
        for step in steps {
            if step["tool"] as? String == "_roles", let snapshot = store?.current {
                out.append("roles: " + snapshot.entries.enumerated().map { "e\($0.offset + 1) \($0.element.identity.role)/\($0.element.identity.subrole) \($0.element.identity.label)" }.joined(separator: "; "))
                continue
            }
            guard let name = step["tool"] as? String, let tool = tools.first(where: { $0.spec.name == name }) else { out.append("no tool \(step["tool"] ?? "?")"); continue }
            var arguments = step["args"] as? [String: Any] ?? [:]
            for (key, value) in arguments {
                guard let text = value as? String, text.hasPrefix("@"), let snapshot = store?.current,
                      let index = snapshot.entries.firstIndex(where: { $0.identity.label == String(text.dropFirst()) }) else { continue }
                arguments[key] = "\(snapshot.id):e\(index + 1)"
            }
            do { out.append("\(name) \(arguments): " + (try await tool.run(arguments)).prefix(1500)) }
            catch { out.append("\(name) \(arguments) FAILED: \(error)") }
            try? await Task.sleep(for: .milliseconds(300))
        }
        return out
    }
}
