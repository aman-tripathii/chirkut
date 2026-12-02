import Foundation
import Testing
@testable import Assistant

@Suite("ModelStore")
struct ModelStoreTests {
    private func tempRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ck-models-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func model(size: Int64, file: String = "m.gguf") -> CatalogModel {
        CatalogModel(id: "t", name: "T", maker: "T", repo: "x/y", file: file, sizeBytes: size,
                     sha256: String(repeating: "0", count: 64), license: "mit", summary: "")
    }

    @Test("SHA-256 matches the standard test vector")
    func sha() throws {
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("abc")
        try Data("abc".utf8).write(to: file)
        #expect(try ModelStore.sha256(of: file) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test("Installed means present with the catalogue's exact size; delete removes it")
    func installed() throws {
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ModelStore(root: root)
        let m = model(size: 4)
        #expect(!store.isInstalled(m))
        try Data("abcd".utf8).write(to: store.installedURL(m))
        #expect(store.isInstalled(m))
        try Data("abc".utf8).write(to: store.installedURL(m))
        #expect(!store.isInstalled(m), "a truncated file is not installed")
        try store.delete(m)
        #expect(!FileManager.default.fileExists(atPath: store.installedURL(m).path))
    }

    @Test("Space check needs the size plus a 10% margin")
    func space() throws {
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ModelStore(root: root)
        #expect(store.hasSpace(for: model(size: 1_000)))
        #expect(!store.hasSpace(for: model(size: Int64.max / 4)))
    }
}
