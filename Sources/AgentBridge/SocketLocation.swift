import Foundation

/// Where the hook socket lives, and the permissions it must have.
///
/// This is a security boundary: whoever can write to this socket can approve an agent's tool
/// calls. The rules, all enforced by the server (docs/ARCHITECTURE.md, "Hook channel"):
/// - a per-user directory with mode 0700, never `/tmp`;
/// - the socket file with mode 0600;
/// - every connection's peer uid checked with `getpeereid` against our own uid.
public enum SocketLocation {
    public static let directoryMode: mode_t = 0o700
    public static let socketMode: mode_t = 0o600

    /// `~/Library/Application Support/Chirkut/run`.
    public static func directory(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home
            .appendingPathComponent("Library/Application Support/Chirkut/run", isDirectory: true)
    }

    /// The socket path. Unix socket paths are capped at 104 bytes on macOS, so this is checked.
    public static func socket(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        directory(home: home).appendingPathComponent("hook.sock", isDirectory: false)
    }

    /// `sockaddr_un.sun_path` holds 104 bytes including the terminating NUL.
    public static let maxPathBytes = 103

    public static func fitsInSockaddr(_ url: URL) -> Bool {
        url.path.utf8.count <= maxPathBytes
    }
}
