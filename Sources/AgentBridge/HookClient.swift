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
}
