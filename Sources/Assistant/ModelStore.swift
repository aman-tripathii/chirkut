import CryptoKit
import Foundation

/// Where downloaded models live, and what is installed.
///
/// Layout under `root`:
/// - `<file>.gguf`: installed, checksum verified at download time
/// - `.partial/<id>.resume`: URLSession resume data for a paused download
/// - `.partial/<id>.download`: a finished download waiting for its checksum
public struct ModelStore: Sendable {
    public let root: URL

    public init(root: URL = ModelStore.defaultRoot) {
        self.root = root
    }

    public static var defaultRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Chirkut/Models", isDirectory: true)
    }

    var partials: URL { root.appendingPathComponent(".partial", isDirectory: true) }

    public func installedURL(_ model: CatalogModel) -> URL {
        root.appendingPathComponent(model.file)
    }

    func resumeDataURL(_ model: CatalogModel) -> URL {
        partials.appendingPathComponent("\(model.id).resume")
    }

    func stagingURL(_ model: CatalogModel) -> URL {
        partials.appendingPathComponent("\(model.id).download")
    }

    /// Installed means present with the catalogue's exact size. The full checksum runs once, when
    /// the download finishes; re-hashing gigabytes on every launch would be wasteful.
    public func isInstalled(_ model: CatalogModel) -> Bool {
        let path = installedURL(model).path
        guard let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int64 else {
            return false
        }
        return size == model.sizeBytes
    }

    public func hasResumeData(_ model: CatalogModel) -> Bool {
        FileManager.default.fileExists(atPath: resumeDataURL(model).path)
    }

    public func delete(_ model: CatalogModel) throws {
        let manager = FileManager.default
        for url in [installedURL(model), resumeDataURL(model), stagingURL(model)] where manager.fileExists(atPath: url.path) {
            try manager.removeItem(at: url)
        }
    }

    /// Bytes free for large files on the volume holding `root`.
    public func availableBytes() -> Int64? {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let values = try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    /// True when there is room for the model plus a 10% margin.
    public func hasSpace(for model: CatalogModel) -> Bool {
        guard let free = availableBytes() else { return true } // unknown: let the download try
        return free >= model.sizeBytes + model.sizeBytes / 10
    }

    /// Hex SHA-256 of a file, read in 8 MB chunks so multi-gigabyte models never sit in memory.
    public static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 8 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
