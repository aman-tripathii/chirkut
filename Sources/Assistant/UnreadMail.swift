import AppKit

/// Unread mail, for "check my email": only read, shown once, and never kept or given to a model.
public struct UnreadMail: Equatable, Sendable {
    public struct Letter: Equatable, Sendable {
        public let from: String
        public let subject: String
    }
    public let count: Int
    public let letters: [Letter]
    public let source: String

    public var words: String {
        guard count > 0 else { return "No unread email in \(source)." }
        let more = count - letters.count
        return "\(count) unread in \(source):\n" + letters.map { "• \($0.from): \($0.subject)" }.joined(separator: "\n") + (more > 0 ? "\nand \(more) more." : "")
    }

    /// Apple Mail when it is open, otherwise Gmail through the browser extension.
    @MainActor
    public static func check(browser: BrowserCall?) async throws -> UnreadMail {
        if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.mail").isEmpty { return try await appleMail() }
        guard let browser else { throw ToolFailure("To check email I need Apple Mail open, or the Chirkut extension in your browser (Settings, Assistant, Browser) with Gmail signed in.") }
        return try parseGmail(try await browser("mail", [:]))
    }

    static func parseGmail(_ data: Data) throws -> UnreadMail {
        let object = try BrowserTools.decode(data), rows = object["letters"] as? [[String: Any]] ?? []
        let letters = rows.prefix(3).map { Letter(from: clean($0["from"]), subject: clean($0["subject"])) }
        return UnreadMail(count: max(object["count"] as? Int ?? 0, rows.count), letters: letters, source: "Gmail")
    }

    private static let script = """
    tell application "Mail"
        set found to (messages of inbox whose read status is false)
        set report to ((count of found) as text)
        repeat with i from 1 to (count of found)
            if i > 3 then exit repeat
            set report to report & linefeed & (sender of item i of found) & tab & (subject of item i of found)
        end repeat
        return report
    end tell
    """

    private static func appleMail() async throws -> UnreadMail {
        let output = await Task.detached { () -> String? in
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script]
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return nil }
            let timer = DispatchWorkItem { process.terminate() }
            DispatchQueue.global().asyncAfter(deadline: .now() + 25, execute: timer)
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            timer.cancel()
            return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
        }.value
        guard let output, let mail = parseAppleMail(output) else { throw ToolFailure("Mail did not answer. Allow it in System Settings, Privacy & Security, Automation, Chirkut.") }
        return mail
    }

    static func parseAppleMail(_ output: String) -> UnreadMail? {
        let lines = output.split(separator: "\n")
        guard let count = lines.first.flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }) else { return nil }
        let letters = lines.dropFirst().prefix(3).map { line -> Letter in
            let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
            let name = (parts.first ?? "").replacingOccurrences(of: #"\s*<[^>]*>"#, with: "", options: .regularExpression)
            return Letter(from: clean(name.isEmpty ? parts.first : name), subject: clean(parts.count > 1 ? parts[1] : ""))
        }
        return UnreadMail(count: count, letters: letters, source: "Mail")
    }

    private static func clean(_ text: Any?) -> String {
        let line = (text as? String ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ").replacingOccurrences(of: "\"", with: "")
        return line.count > 60 ? line.prefix(58) + "…" : line
    }
}
