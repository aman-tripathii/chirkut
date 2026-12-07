import Foundation

/// Helpers inside a downloaded Chirkut carry macOS's quarantine flag, and Gatekeeper may refuse to
/// run or load them although the user approved Chirkut itself. They are part of the approved app,
/// so Chirkut runs them from a copy of its own without the flag.
public enum RunnableCopy {
    static let flag = "com.apple.quarantine"

    /// Application Support/Chirkut.
    public static var support: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Chirkut")
    }

    public static func isQuarantined(_ url: URL) -> Bool {
        getxattr(url.path, flag, nil, 0, 0, XATTR_NOFOLLOW) >= 0
    }

    /// `folder` itself when `probe` (a file in it) is not flagged. Otherwise
    /// `<support>/<name>-<version>`, copied once per version with every flag removed; copies of
    /// other versions are deleted. Falls back to `folder` if the copy fails.
    public static func of(_ folder: URL, probe: String, name: String, version: String, support: URL = support) -> URL {
        guard isQuarantined(folder.appendingPathComponent(probe)) else { return folder }
        let files = FileManager.default
        let target = support.appendingPathComponent("\(name)-\(version)")
        let marker = target.appendingPathComponent(".clean")
        if files.fileExists(atPath: marker.path) { return target }
        do {
            try files.createDirectory(at: support, withIntermediateDirectories: true)
            for old in try files.contentsOfDirectory(atPath: support.path) where old.hasPrefix("\(name)-") {
                try? files.removeItem(at: support.appendingPathComponent(old))
            }
            try files.copyItem(at: folder, to: target)
            removexattr(target.path, flag, XATTR_NOFOLLOW)
            for path in try files.subpathsOfDirectory(atPath: target.path) {
                removexattr(target.appendingPathComponent(path).path, flag, XATTR_NOFOLLOW)
            }
            try Data().write(to: marker)
            return target
        } catch {
            return folder
        }
    }
}
