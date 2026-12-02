import Foundation
import Testing
@testable import Assistant

/// Real downloads through URLSession, from local files, so no network is needed.
@Suite("ModelDownloader")
@MainActor
struct ModelDownloaderTests {
    private func fixture(bytes: Int) throws -> (root: URL, source: URL, sha: String) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ck-dl-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("source.gguf")
        var data = Data(count: bytes)
        for index in 0..<bytes { data[index] = UInt8(truncatingIfNeeded: index &* 31) }
        try data.write(to: source)
        return (root, source, try ModelStore.sha256(of: source))
    }

    private func model(_ source: URL, size: Int, sha: String) -> CatalogModel {
        CatalogModel(id: "fixture", name: "Fixture", maker: "Test", repo: "test/fixture", file: "fixture.gguf",
                     sizeBytes: Int64(size), sha256: sha, license: "mit", summary: "", downloadURL: source)
    }

    /// Waits for a settled state (installed or failed), up to 10 s.
    private func settle(_ downloader: ModelDownloader, _ model: CatalogModel) async -> ModelDownloader.State {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            switch downloader.state(model) {
            case .installed, .failed: return downloader.state(model)
            default: try? await Task.sleep(for: .milliseconds(20))
            }
        }
        return downloader.state(model)
    }

    @Test("A download whose checksum matches is installed under its catalogue name")
    func installs() async throws {
        let (root, source, sha) = try fixture(bytes: 300_000)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ModelStore(root: root.appendingPathComponent("Models"))
        let m = model(source, size: 300_000, sha: sha)
        let downloader = ModelDownloader(store: store)
        downloader.catalogue = [m]

        downloader.download(m)
        #expect(await settle(downloader, m) == .installed)
        #expect(store.isInstalled(m))
        #expect(try ModelStore.sha256(of: store.installedURL(m)) == sha)
    }

    @Test("A checksum mismatch is deleted and reported, never installed")
    func rejectsMismatch() async throws {
        let (root, source, _) = try fixture(bytes: 200_000)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ModelStore(root: root.appendingPathComponent("Models"))
        let m = model(source, size: 200_000, sha: String(repeating: "a", count: 64))
        let downloader = ModelDownloader(store: store)
        downloader.catalogue = [m]

        downloader.download(m)
        guard case .failed(let message) = await settle(downloader, m) else {
            Issue.record("expected a failure"); return
        }
        #expect(message.contains("checksum"))
        #expect(!FileManager.default.fileExists(atPath: store.installedURL(m).path))
        #expect(!FileManager.default.fileExists(atPath: store.stagingURL(m).path))
    }

    @Test("Not enough disk space fails before downloading anything")
    func noSpace() throws {
        let (root, source, sha) = try fixture(bytes: 10)
        defer { try? FileManager.default.removeItem(at: root) }
        let huge = CatalogModel(id: "fixture", name: "Huge", maker: "Test", repo: "t/h", file: "h.gguf",
                                sizeBytes: Int64.max / 4, sha256: sha, license: "mit", summary: "", downloadURL: source)
        let downloader = ModelDownloader(store: ModelStore(root: root.appendingPathComponent("Models")))
        downloader.catalogue = [huge]
        downloader.download(huge)
        guard case .failed(let message) = downloader.state(huge) else {
            Issue.record("expected a failure"); return
        }
        #expect(message.contains("disk space"))
    }
}
