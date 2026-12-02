import Darwin
import Foundation

/// The hook side of the channel, used by `chirkut-hook`.
///
/// Every failure returns nil, which `chirkut-hook` turns into "print nothing, exit 0", so the agent
/// falls back to its own prompt (CLAUDE.md rule 3). It never blocks longer than `timeout`.
public enum HookClient {
    /// Largest reply accepted from the app.
    static let maxReplyBytes = 1 << 20

    /// Sends one hook payload to Chirkut and returns its reply, or nil for "no decision".
    ///
    /// Refuses to connect unless the socket's directory is a private directory owned by us, so a
    /// socket planted by another user can never answer.
    public static func exchange(
        payload: Data,
        socketURL: URL = SocketLocation.socket(),
        timeout: TimeInterval
    ) -> Data? {
        guard !payload.isEmpty else { return nil }
        let directory = socketURL.deletingLastPathComponent().path
        guard SocketIO.isPrivateDirectory(directory, ownedBy: getuid()) else { return nil }
        guard var address = SocketIO.address(for: socketURL.path) else { return nil }

        let fd = SocketIO.makeSocket()
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        let connected = SocketIO.withSockaddr(&address) { connect(fd, $0, $1) }
        guard connected == 0 else { return nil }
        guard SocketIO.writeAll(fd, payload) else { return nil }
        shutdown(fd, SHUT_WR)

        let deadline = Date().addingTimeInterval(timeout)
        guard let reply = SocketIO.readToEnd(fd, limit: maxReplyBytes, until: deadline),
              !reply.isEmpty,
              case .object = try? JSONDecoder().decode(JSONValue.self, from: reply)
        else { return nil }
        return reply
    }

    /// Wraps Claude Code's status-line JSON as a `StatusLine` event for the app. Nil when the
    /// input is not a JSON object with a session id.
    public static func statusEvent(from statusJSON: Data) -> Data? {
        guard case .object(let status)? = try? JSONDecoder().decode(JSONValue.self, from: statusJSON),
              case .string(let sessionID)? = status["session_id"]
        else { return nil }
        var event: [String: JSONValue] = [
            "session_id": .string(sessionID),
            "hook_event_name": .string("StatusLine"),
            "status": .object(status),
        ]
        if let cwd = StatusSnapshot(.object(status)).currentDir { event["cwd"] = .string(cwd) }
        return try? JSONEncoder().encode(JSONValue.object(event))
    }
    /// The payload with `"chirkut_agent": <agent>` added, so the app knows who sent it. Anything
    /// that is not a JSON object is passed through untouched (the app then treats it as before).
    public static func tagged(_ payload: Data, agent: String?) -> Data {
        guard let agent, case .object(var object)? = try? JSONDecoder().decode(JSONValue.self, from: payload),
              let tagged = try? JSONEncoder().encode(JSONValue.object({ object["chirkut_agent"] = .string(agent); return object }()))
        else { return payload }
        return tagged
    }
}

/// The user's own status line, saved when Chirkut's replaced it, so it keeps running (chained)
/// and comes back on uninstall.
public enum StatusLineChain {
    /// `~/Library/Application Support/Chirkut/statusline-original.json`.
    public static func savedURL(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library/Application Support/Chirkut/statusline-original.json")
    }

    /// The saved original `statusLine` object, if any.
    public static func savedOriginal(at url: URL = savedURL()) -> OrderedJSON? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? OrderedJSON.parse(data)
    }

    /// Runs the original status-line command with the same stdin and returns its stdout, or nil
    /// when there is none or it fails. Bounded so a slow script cannot stall the terminal.
    public static func runOriginal(input: Data, at url: URL = savedURL(), timeout: TimeInterval = 2) -> Data? {
        guard let command = savedOriginal(at: url)?["command"]?.stringValue, !command.isEmpty else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        let stdin = Pipe()
        let stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        stdin.fileHandleForWriting.write(input)
        try? stdin.fileHandleForWriting.close()

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning, Date() < deadline { usleep(10_000) }
        if process.isRunning {
            process.terminate()
            return nil
        }
        return stdout.fileHandleForReading.readDataToEndOfFile()
    }
}
