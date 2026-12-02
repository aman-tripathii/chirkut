import Foundation

/// Plan usage straight from Claude Code, for when no terminal session sends a status line (the
/// VS Code extension does not seem to run one). Runs `claude --print` in stream-json mode and asks
/// only `initialize` then `get_usage`: the numbers `/usage` shows. No prompt is sent, so no model
/// tokens are used, and Chirkut never touches Claude's credentials: Claude reads its own.
///
/// Verified live 2026-12-02 against Claude Code 2.1.334 (answer in about 1 s). The control
/// request is the one OpenBar uses (GPL; idea only, written from scratch here).
public enum ClaudeUsage {
    public struct Reading: Equatable, Sendable {
        public let fiveHour: RateWindow?
        public let sevenDay: RateWindow?
    }

    /// Arguments that keep the probe inert: no hooks (Chirkut's own would fire), no tools, no
    /// MCP servers, no saved settings, nothing written to session history.
    static let arguments = ["--print", "--input-format", "stream-json", "--output-format", "stream-json",
                            "--verbose", "--no-session-persistence", "--tools", "", "--strict-mcp-config",
                            "--mcp-config", "{\"mcpServers\":{}}", "--setting-sources", "",
                            "--settings", "{\"disableAllHooks\":true}"]

    /// Where `claude` usually lives; a GUI app does not inherit the shell's PATH.
    public static func findExecutable(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL? {
        let candidates = ["/opt/homebrew/bin/claude", "/usr/local/bin/claude",
                          home.appendingPathComponent(".claude/local/claude").path,
                          home.appendingPathComponent(".local/bin/claude").path]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }.map(URL.init(fileURLWithPath:))
    }

    /// The `get_usage` answer's `response` object, parsed. Nil when Claude reports no rate limits
    /// (signed out, or an API-key account) or neither window is present.
    public static func parse(_ response: JSONValue, now: Date = Date()) -> Reading? {
        guard response["rate_limits_available"] == .bool(true), let limits = response["rate_limits"] else { return nil }
        func window(_ key: String) -> RateWindow? {
            guard case .number(let used)? = limits[key]?["utilization"], used.isFinite,
                  let text = limits[key]?["resets_at"]?.stringValue, let resets = date(text), resets > now
            else { return nil }
            return RateWindow(usedPercent: min(100, max(0, used)), resetsAt: resets)
        }
        let reading = Reading(fiveHour: window("five_hour"), sevenDay: window("seven_day"))
        return reading.fiveHour == nil && reading.sevenDay == nil ? nil : reading
    }

    static func date(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return withFraction.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }

    /// Runs the probe. Blocking; call off the main thread. Nil on any failure or after `timeout`.
    public static func fetch(executable: URL, timeout: TimeInterval = 15) -> Reading? {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        defer { if process.isRunning { process.terminate() } }

        func send(_ id: String, _ request: [String: JSONValue]) {
            let message: JSONValue = .object(["type": .string("control_request"), "request_id": .string(id),
                                              "request": .object(request)])
            guard var line = try? JSONEncoder().encode(message) else { return }
            line.append(0x0A)
            try? input.fileHandleForWriting.write(contentsOf: line)
        }

        let reader = LineReader(output.fileHandleForReading, deadline: Date().addingTimeInterval(timeout))
        send("init", ["subtype": .string("initialize")])
        guard reader.response(for: "init") != nil else { return nil }
        send("usage", ["subtype": .string("get_usage"), "skip_behaviors": .bool(true)])
        guard let answer = reader.response(for: "usage"), answer["subtype"]?.stringValue == "success",
              let body = answer["response"] else { return nil }
        return parse(body)
    }

    /// Reads newline-delimited JSON from the probe until a matching control_response.
    final class LineReader {
        private let handle: FileHandle
        private let deadline: Date
        private var buffer = Data()

        init(_ handle: FileHandle, deadline: Date) {
            self.handle = handle
            self.deadline = deadline
        }

        func response(for id: String) -> JSONValue? {
            while Date() < deadline {
                if let newline = buffer.firstIndex(of: 0x0A) {
                    let line = buffer[buffer.startIndex..<newline]
                    buffer.removeSubrange(buffer.startIndex...newline)
                    guard let message = try? JSONDecoder().decode(JSONValue.self, from: Data(line)),
                          message["type"]?.stringValue == "control_response",
                          let response = message["response"], response["request_id"]?.stringValue == id
                    else { continue }
                    return response
                }
                guard SocketIO.waitReadable(handle.fileDescriptor, until: deadline) else { return nil }
                let chunk = handle.availableData
                if chunk.isEmpty { return nil }
                buffer.append(chunk)
            }
            return nil
        }
    }
}
