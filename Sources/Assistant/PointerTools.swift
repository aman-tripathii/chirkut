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
        if let app = NSRunningApplication(processIdentifier: pid), NSWorkspace.shared.frontmostApplication?.processIdentifier != pid {
            NSApp.yieldActivation(to: app)
            app.activate()
            try await Task.sleep(for: .milliseconds(300))
        }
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
        var element: AXUIElement? = hit
        for _ in 0..<12 {
            guard let current = element else { break }
            if CFEqual(current, expected) { return }
            element = AX.element(current, kAXParentAttribute)
        }
        throw ToolFailure("Something else is at that element's place on screen, so Chirkut did not click.")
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
        guard let window = ScreenFeed.frontWindow(of: app.processIdentifier) else { throw ToolFailure("\(app.localizedName ?? "That app") has no window open.") }
        let capture = try await ScreenFeed.capture(window: window.id, frame: window.frame)
        let lines = try await ScreenText.recognize(capture.image, in: capture.frame, accurate: true)
        let (frame, text) = try ScreenText.target(query, in: lines).get()
        let point = try await Pointer.click(frame, pid: app.processIdentifier, expected: nil, poster: poster)
        log.record("clicked \u{201C}\(text)\u{201D} in \(app.localizedName ?? "an app")", undo: nil)
        return "Clicked \u{201C}\(text)\u{201D} in \(app.localizedName ?? "the app") at \(Int(point.x)), \(Int(point.y)). Take a ui_snapshot or read the screen to see the result."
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
