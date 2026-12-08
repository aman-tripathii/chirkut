import AppKit
import ApplicationServices
import Foundation
import Vision

// Read-only tools (docs/ASSISTANT-PLAN.md, step B). They run without asking, keep their data on
// the Mac, and return plain text. Mirai's rule: the Mac's own APIs first, pixels last.

public enum ReadTools {
    /// Every read tool except the calendar, which the app adds (it owns the calendar store).
    @MainActor
    public static func all() -> [AgentTool] {
        [FrontAppTool(), WindowTextTool(), ScreenTextTool(), ClipboardTool(),
         SpotlightTool(), RecentFilesTool(), CurrentTimeTool()]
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
                        description: "Reads the visible text of the front app's window (labels, fields, content) through Accessibility. Prefer this over read_screen_text.")

    static let maxDepth = 24, maxChildren = 60, maxNodes = 4000

    func run(_ arguments: [String: Any]) async throws -> String {
        guard AXIsProcessTrusted() else {
            throw ToolFailure("Chirkut needs Accessibility access to read windows: System Settings, Privacy & Security, Accessibility, then turn on Chirkut. Until then, read_screen_text can read the window's pixels.")
        }
        guard let front = TargetApp.current else { throw ToolFailure("No app is in front.") }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 1.0)
        var window: CFTypeRef?
        if AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) != .success {
            AXUIElementCopyAttributeValue(app, kAXMainWindowAttribute as CFString, &window)
        }
        guard let window, CFGetTypeID(window) == AXUIElementGetTypeID() else {
            throw ToolFailure("\(front.localizedName ?? "The app") has no readable window.")
        }
        var lines: [String] = []
        var budget = Self.maxNodes
        Self.walk(window as! AXUIElement, depth: 0, budget: &budget, into: &lines)
        let text = Self.dedupe(lines).joined(separator: "\n")
        return "Window of \(front.localizedName ?? "app"):\n" + (text.isEmpty ? "(no text exposed)" : text)
    }

    static func walk(_ element: AXUIElement, depth: Int, budget: inout Int, into lines: inout [String]) {
        guard depth <= maxDepth, budget > 0 else { return }
        budget -= 1
        if string(element, kAXRoleAttribute) == "AXSecureTextField" { return }   // never read passwords
        for attribute in [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute] {
            if let text = string(element, attribute)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                lines.append(String(text.prefix(2000)))
            }
        }
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success,
              let list = children as? [AXUIElement] else { return }
        for child in list.prefix(maxChildren) { walk(child, depth: depth + 1, budget: &budget, into: &lines) }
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
        let predicate = NSPredicate(format: "(kMDItemDisplayName CONTAINS[cd] %@) OR (kMDItemTextContent CONTAINS[cd] %@)", query, query)
        let paths = await MetadataSearch.run(predicate, limit: limit)
        return paths.isEmpty ? "Nothing found for \"\(query)\"." : paths.joined(separator: "\n")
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
        query.disableUpdates()
        let paths = (0..<min(query.resultCount, limit)).compactMap {
            (query.result(at: $0) as? NSMetadataItem)?.value(forAttribute: NSMetadataItemPathKey) as? String
        }
        query.stop()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        continuation.resume(returning: paths)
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
