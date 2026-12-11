import AppKit
import ApplicationServices
import Foundation
import JavaScriptCore
import Vision

// Read-only tools (docs/ASSISTANT-PLAN.md, step B). They run without asking, keep their data on
// the Mac, and return plain text. Mirai's rule: the Mac's own APIs first, pixels last.

public enum ReadTools {
    /// Every read tool except the calendar, which the app adds (it owns the calendar store).
    @MainActor
    public static func all() -> [AgentTool] {
        [FrontAppTool(), WindowTextTool(), ScreenTextTool(), ClipboardTool(),
         SpotlightTool(), RecentFilesTool(), CurrentTimeTool(), CalculateTool()]
    }
}

public struct ToolFailure: LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

@MainActor
final class FrontAppTool: AgentTool {
    let spec = ToolSpec(name: "front_app",
                        description: "The app in front, and the other apps that are open.")

    func run(_ arguments: [String: Any]) async throws -> String {
        let front = TargetApp.current
        let others = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0 != front && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            .compactMap(\.localizedName).sorted()
        return """
        Front app: \(front?.localizedName ?? "unknown") (\(front?.bundleIdentifier ?? "?"))
        Also open: \(others.joined(separator: ", "))
        """
    }
}

/// The text of the front window from the accessibility tree (titles, values, labels). Walk
/// limits as in FlayrLabs/max (MIT): depth 24, 60 children per element, a node budget.
@MainActor
final class WindowTextTool: AgentTool {
    let spec = ToolSpec(name: "read_front_window",
                        description: "Reads what is visible in the front app's window: the page, document, chat or code on screen. Use for: what is on my screen, summarise this, tell me more about this.")

    static let maxDepth = 60, maxChildren = 300, maxNodes = 9000
    /// Less than this from a window means its content was not given out (Chrome gives only its tabs).
    static let enough = 250

    func run(_ arguments: [String: Any]) async throws -> String {
        guard AXIsProcessTrusted() else {
            throw ToolFailure("Chirkut needs Accessibility access to read windows: System Settings, Privacy & Security, Accessibility, then turn on Chirkut.")
        }
        guard let front = TargetApp.current else { throw ToolFailure("No app is in front.") }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 1.0)
        let name = front.localizedName ?? "the app"
        var (title, text) = Self.read(app)
        if text.count < Self.enough, AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue) == .success {
            // Electron apps (editors, chats) build their text only when asked, in about two seconds.
            for _ in 0..<5 where text.count < Self.enough {
                try await Task.sleep(for: .milliseconds(600))
                (title, text) = Self.read(app)
            }
        }
        if text.count < Self.enough {
            if CGPreflightScreenCaptureAccess(), let seen = try? await ScreenTextTool().run([:]), seen.count > text.count { return "Window \u{201C}\(title)\u{201D} of \(name). " + seen }
            CGRequestScreenCaptureAccess()
            throw ToolFailure("\(name) (window: \(title)) does not give out its content, only its title. To read it, Chirkut needs Screen Recording: System Settings, Privacy & Security, Screen & System Audio Recording, turn on Chirkut, then ask again.")
        }
        return "Visible in \(name), window \u{201C}\(title)\u{201D}:\n" + text
    }

    private static func read(_ app: AXUIElement) -> (title: String, text: String) {
        var found: CFTypeRef?
        if AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &found) != .success { AXUIElementCopyAttributeValue(app, kAXMainWindowAttribute as CFString, &found) }
        guard let found, CFGetTypeID(found) == AXUIElementGetTypeID() else { return ("", "") }
        let window = found as! AXUIElement
        var lines: [String] = [], budget = maxNodes
        walk(window, in: frame(window), depth: 0, budget: &budget, into: &lines)
        return (string(window, kAXTitleAttribute) ?? "", dedupe(lines).joined(separator: "\n"))
    }

    static func frame(_ element: AXUIElement) -> CGRect? {
        var value: CFTypeRef?
        var rect = CGRect.zero
        guard AXUIElementCopyAttributeValue(element, "AXFrame" as CFString, &value) == .success, let value, CFGetTypeID(value) == AXValueGetTypeID(), AXValueGetValue(value as! AXValue, .cgRect, &rect) else { return nil }
        return rect
    }

    /// Text only, and only where it can be seen: no toolbars, tab strips or menus, nothing scrolled away.
    static func walk(_ element: AXUIElement, in window: CGRect?, depth: Int, budget: inout Int, into lines: inout [String]) {
        guard depth <= maxDepth, budget > 0 else { return }
        budget -= 1
        let role = string(element, kAXRoleAttribute) ?? ""
        if string(element, kAXSubroleAttribute) == "AXSecureTextField" || role == "AXSecureTextField" { return }   // never read passwords
        if ["AXToolbar", "AXTabGroup", "AXMenuBar", "AXMenu", "AXScrollBar", "AXRadioButton", "AXMenuButton"].contains(role), depth > 0 {
            // A tab view's content sits beside its tabs: skip only the tab buttons of a small strip.
            if role != "AXTabGroup" || (frame(element)?.height ?? 0) < 80 { return }
        }
        if ["AXStaticText", "AXTextArea", "AXTextField", "AXHeading", "AXCell"].contains(role) || role == "AXButton" && depth > 0 {
            let text = (string(element, kAXValueAttribute) ?? string(element, role == "AXButton" ? kAXTitleAttribute : kAXDescriptionAttribute) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty, role != "AXButton" || text.count > 12, let window, let place = frame(element), place.intersects(window), place.height > 1 {
                lines.append(String(text.prefix(3000)))
                if role == "AXTextArea" || role == "AXTextField" { return }
            }
        }
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success, let list = children as? [AXUIElement] else { return }
        for child in list.prefix(maxChildren) { walk(child, in: window, depth: depth + 1, budget: &budget, into: &lines) }
    }

    static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    /// Drops consecutive repeats (a label and its value often match).
    static func dedupe(_ lines: [String]) -> [String] {
        var out: [String] = []
        for line in lines where out.last != line { out.append(line) }
        return out
    }
}

/// Reads the front window's pixels with Vision OCR, for apps that expose no accessible text.
/// The screenshot is the window only (`screencapture -l`, as Max does), stays in a temporary
/// file that is deleted at once, and is never sent anywhere: only the recognised text returns.
@MainActor
final class ScreenTextTool: AgentTool {
    let spec = ToolSpec(name: "read_screen_text",
                        description: "Reads the text in the front window's pixels with on-device OCR. Use when read_front_window finds no text.")

    func run(_ arguments: [String: Any]) async throws -> String {
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            throw ToolFailure("Chirkut needs Screen Recording access to read the screen: System Settings, Privacy & Security, Screen & System Audio Recording. Then ask again.")
        }
        guard let front = TargetApp.current, let windowID = Self.frontWindowID(of: front.processIdentifier) else {
            throw ToolFailure("No window to read.")
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-ocr-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        let capture = Process()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        capture.arguments = ["-x", "-o", "-l", String(windowID), file.path]
        try capture.run()
        capture.waitUntilExit()
        guard capture.terminationStatus == 0, let image = NSImage(contentsOf: file)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw ToolFailure("Could not capture the window.")
        }
        let text = try await Self.recognize(image)
        return "Text read from \(front.localizedName ?? "the window"):\n" + (text.isEmpty ? "(no text found)" : text)
    }

    /// The front app's frontmost normal window (window list order is front to back).
    static func frontWindowID(of pid: pid_t) -> CGWindowID? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.first { ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 }
            .flatMap { $0[kCGWindowNumber as String] as? CGWindowID }
    }

    nonisolated static func recognize(_ image: CGImage) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let request = VNRecognizeTextRequest { request, error in
                if let error { continuation.resume(throwing: error); return }
                let lines = (request.results as? [VNRecognizedTextObservation] ?? []).compactMap { $0.topCandidates(1).first?.string }
                continuation.resume(returning: lines.joined(separator: "\n"))
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            do { try VNImageRequestHandler(cgImage: image).perform([request]) } catch { continuation.resume(throwing: error) }
        }
    }
}

@MainActor
final class ClipboardTool: AgentTool {
    let spec = ToolSpec(name: "read_clipboard", description: "The text currently on the clipboard.")

    func run(_ arguments: [String: Any]) async throws -> String {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else { return "The clipboard has no text." }
        return text
    }
}

/// Spotlight through NSMetadataQuery: the user's own files, newest first.
@MainActor
final class SpotlightTool: AgentTool {
    let spec = ToolSpec(name: "spotlight_search",
                        description: "Finds files on this Mac by name or content with Spotlight. Returns paths, newest first.",
                        parameters: [ToolParameter("query", .string, "Words to look for"),
                                     ToolParameter("limit", .integer, "How many results (default 15, at most 40)", required: false)])

    func run(_ arguments: [String: Any]) async throws -> String {
        let query = (arguments["query"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { throw ToolFailure("Give some words to search for.") }
        let limit = min(max((arguments["limit"] as? Int) ?? 15, 1), 40)
        let predicate = Self.predicate(for: query)
        let paths = await MetadataSearch.run(predicate, limit: limit)
        return paths.isEmpty ? "Nothing found for \"\(query)\"." : paths.joined(separator: "\n")
    }

    /// Each word must appear in the name or the text, in any order and with anything between them:
    /// "chirkut suite invoice" finds chirkut-suite-invoice-march.txt, which the whole phrase did
    /// not (the task suite, 2026-12-11).
    nonisolated static func predicate(for query: String) -> NSPredicate {
        var words = query.split(whereSeparator: { $0.isWhitespace || $0 == "-" || $0 == "_" }).map(String.init).prefix(6)
        // Only separators ("-"): an AND of nothing would match every file.
        if words.isEmpty { words = [query] }
        let each = words.map { NSPredicate(format: "(kMDItemDisplayName CONTAINS[cd] %@) OR (kMDItemTextContent CONTAINS[cd] %@)", $0, $0) }
        return each.count == 1 ? each[0] : NSCompoundPredicate(andPredicateWithSubpredicates: Array(each))
    }
}

@MainActor
final class RecentFilesTool: AgentTool {
    let spec = ToolSpec(name: "recent_files",
                        description: "Files the user opened recently, newest first.",
                        parameters: [ToolParameter("days", .integer, "How many days back (default 3)", required: false)])

    func run(_ arguments: [String: Any]) async throws -> String {
        let days = min(max((arguments["days"] as? Int) ?? 3, 1), 60)
        let since = Date().addingTimeInterval(-Double(days) * 86_400)
        let predicate = NSPredicate(format: "kMDItemLastUsedDate >= %@ AND kMDItemContentTypeTree != 'public.folder'", since as NSDate)
        let paths = await MetadataSearch.run(predicate, limit: 25, sortKey: NSMetadataItemLastUsedDateKey)
        return paths.isEmpty ? "No files opened in the last \(days) days." : paths.joined(separator: "\n")
    }
}

/// Not inside a package, a build folder, the Library or a hidden folder.
func isOwnFile(_ path: String) -> Bool {
    !path.split(separator: "/").contains { $0.hasPrefix(".") || ["node_modules", "Library", "site-packages", "Pods", "DerivedData", "vendor"].contains($0) }
}

/// Files whose name has all the words, newest first: what "find the file ..." means when spoken.
@MainActor
public func filesNamed(_ words: String, limit: Int = 4) async -> [URL] {
    let parts = words.split(separator: " ").map { NSPredicate(format: "kMDItemDisplayName CONTAINS[cd] %@", String($0)) }
    guard let first = parts.first else { return [] }
    // NSMetadataQuery throws an exception for an AND of one.
    let found = await MetadataSearch.run(parts.count == 1 ? first : NSCompoundPredicate(andPredicateWithSubpredicates: parts), limit: 400)
    return found.filter(isOwnFile).prefix(limit).map { URL(fileURLWithPath: $0) }
}

/// One Spotlight query in the user's home, answered when gathering finishes or after 5 s
/// (a cold index can be slow; answer with what it has).
@MainActor
final class MetadataSearch {
    private let query = NSMetadataQuery()
    private let limit: Int
    private var continuation: CheckedContinuation<[String], Never>?
    private var observer: NSObjectProtocol?

    private init(_ predicate: NSPredicate, limit: Int, sortKey: String) {
        self.limit = limit
        query.predicate = predicate
        query.searchScopes = [NSMetadataQueryUserHomeScope]
        query.sortDescriptors = [NSSortDescriptor(key: sortKey, ascending: false)]
    }

    static func run(_ predicate: NSPredicate, limit: Int, sortKey: String = NSMetadataItemFSContentChangeDateKey) async -> [String] {
        let search = MetadataSearch(predicate, limit: limit, sortKey: sortKey)
        return await search.start()
    }

    private func start() async -> [String] {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            observer = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.finish() }
            }
            query.start()
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(5))
                self?.finish()
            }
        }
    }

    private func finish() {
        guard let continuation else { return }
        self.continuation = nil
        // Stopped first, so the results are final: reading a sorted result while Spotlight was still
        // gathering a large match (the 5 s cut-off) held the main thread for minutes and froze the
        // app (the task suite, 2026-12-11).
        query.stop()
        query.disableUpdates()
        let paths = (0..<min(query.resultCount, limit)).compactMap {
            (query.result(at: $0) as? NSMetadataItem)?.value(forAttribute: NSMetadataItemPathKey) as? String
        }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        continuation.resume(returning: paths)
    }
}

/// Small models get sums wrong and say them with confidence.
@MainActor
final class CalculateTool: AgentTool {
    let spec = ToolSpec(name: "calculate", description: "Works out a sum exactly. Use it for every calculation.",
                        parameters: [ToolParameter("expression", .string, "A sum with numbers and + - * / ( ) or %, for example 4500 * 18 / 100 or 18% of 4500")])

    func run(_ arguments: [String: Any]) async throws -> String {
        let raw = arguments["expression"] as? String ?? ""
        // "50 + 100 + 10%" or "17% of 200 + 5%": which number a percent belongs to is a guess, and a
        // confident wrong number is worse than asking (the second review, 2026-12-11).
        let spelled = raw.lowercased().replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "÷", with: "/").replacingOccurrences(of: "x", with: "*")
        if spelled.contains("%") || spelled.contains("percent"), spelled.filter({ "+-*/".contains($0) }).count > 1 || spelled.filter({ $0 == "%" }).count > 1 {
            throw ToolFailure("Too many steps around a percent. Work it out one step at a time, for example (50 + 100) * 110 / 100.")
        }
        let text = Self.normalized(raw)
        // Nothing but a sum ever reaches the script engine.
        guard text.count <= 200, text.range(of: #"^[0-9+\-*/(). ]+$"#, options: .regularExpression) != nil, !text.contains("//"), !text.contains("/*"), !text.contains("**"),
              let value = JSContext()?.evaluateScript(text), value.isNumber, value.toDouble().isFinite else { throw ToolFailure("Give only numbers and + - * / ( ). For 18 percent of 4500 write 4500 * 18 / 100.") }
        return "\(text) = " + value.toDouble().formatted(.number.precision(.fractionLength(0...4)))
    }

    /// Models write sums the way people say them: "17% of 2340", "17 percent of 2,340", "15%".
    /// The task suite caught Apple's model sending "17% of 2340", getting an error and guessing
    /// 408 (2026-12-11), so those forms become plain arithmetic first.
    nonisolated static func normalized(_ expression: String) -> String {
        var text = expression.lowercased().replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: " percent", with: "%").replacingOccurrences(of: "x", with: "*")
        // "A% of B" -> "(B * A / 100)".
        text = text.replacingOccurrences(of: #"(\d+(?:\.\d+)?)\s*%\s*of\s*(\d+(?:\.\d+)?)"#, with: "($2 * $1 / 100)", options: .regularExpression)
        // "A + B%" and "A - B%" mean A plus or minus B percent of A, as people say it ("100 + 10%" is 110).
        text = text.replacingOccurrences(of: #"(\d+(?:\.\d+)?)\s*([+-])\s*(\d+(?:\.\d+)?)\s*%"#, with: "($1 * (1 $2 $3 / 100))", options: .regularExpression)
        // A bare "A%" -> "(A / 100)".
        text = text.replacingOccurrences(of: #"(\d+(?:\.\d+)?)\s*%"#, with: "($1 / 100)", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespaces)
    }
}

@MainActor
final class CurrentTimeTool: AgentTool {
    let spec = ToolSpec(name: "current_time", description: "The current date, time and time zone.")

    func run(_ arguments: [String: Any]) async throws -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .full
        formatter.timeStyle = .short
        return "\(formatter.string(from: Date())) (\(TimeZone.current.identifier))"
    }
}
