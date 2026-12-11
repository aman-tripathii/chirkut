import Foundation
import Testing
@testable import Assistant

/// Models a person already pulled for something else (Ollama, LM Studio, the terminal) should
/// work in Chirkut without a second download (2026-12-11).
@Suite("Models already on this Mac")
struct FoundModelsTests {
    /// A fake home folder; GGUF files are sparse, so 60 MB costs nothing on disk.
    private func home() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("found-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ path: String, in home: URL, magic: String = "GGUF", bytes: UInt64 = 60_000_000) throws {
        let url = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: url.path, contents: Data(magic.utf8))
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: bytes)
        try handle.close()
    }

    @Test("GGUF files in LM Studio's folder; projector files, later shards, small and fake files are skipped")
    func files() throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home) }
        try write(".lmstudio/models/qwen/Qwen3-4B-GGUF/Qwen3-4B-Q4_K_M.gguf", in: home)
        try write(".lmstudio/models/qwen/Qwen3-4B-GGUF/mmproj-Qwen3-4B.gguf", in: home)
        try write(".lmstudio/models/big/Big-00001-of-00002.gguf", in: home)
        try write(".lmstudio/models/big/Big-00002-of-00002.gguf", in: home)
        try write(".lmstudio/models/tiny/tiny.gguf", in: home, bytes: 1_000)
        try write(".lmstudio/models/fake/fake.gguf", in: home, magic: "NOPE")
        let names = FoundModels.findFiles(home: home).map(\.name)
        #expect(names == ["Big-00001-of-00002", "Qwen3-4B-Q4_K_M"])
    }

    @Test("Ollama's blobs, named the way `ollama list` names them")
    func ollama() throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home) }
        let root = ".ollama/models"
        try write("\(root)/blobs/sha256-aaa", in: home)
        try write("\(root)/blobs/sha256-bbb", in: home)
        for (path, digest) in [("registry.ollama.ai/library/llama3.2/3b", "aaa"), ("hf.co/someone/tiny-model/Q4_K_M", "bbb")] {
            let manifest = #"{"layers":[{"mediaType":"application/vnd.ollama.image.template","digest":"sha256:zzz"},{"mediaType":"application/vnd.ollama.image.model","digest":"sha256:\#(digest)","size":60000000}]}"#
            let url = home.appendingPathComponent("\(root)/manifests/\(path)")
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(manifest.utf8).write(to: url)
        }
        let found = FoundModels.findFiles(home: home)
        #expect(found.map(\.name) == ["hf.co/someone/tiny-model:Q4_K_M", "llama3.2:3b"])
        #expect(found.allSatisfy { $0.origin == "Ollama" && $0.bytes == 60_000_000 })
        #expect(found.last?.source == .file(home.appendingPathComponent("\(root)/blobs/sha256-aaa").resolvingSymlinksInPath()))
    }

    @Test("A server's model list, without embedding models")
    func serverList() {
        let json = #"{"object":"list","data":[{"id":"llama3.2:3b"},{"id":"nomic-embed-text:latest"},{"id":"qwen3:8b"}]}"#
        #expect(FoundModels.parseModelList(Data(json.utf8)) == ["llama3.2:3b", "qwen3:8b"])
        #expect(FoundModels.parseModelList(Data("<html>".utf8)).isEmpty)
    }

    @Test("A chosen model survives a restart: it is saved and read back whole")
    func codable() throws {
        let model = FoundModel(name: "qwen3:8b", origin: "Ollama", source: .server(base: URL(string: "http://127.0.0.1:11434/v1")!, model: "qwen3:8b"), bytes: nil)
        let back = try JSONDecoder().decode(FoundModel.self, from: JSONEncoder().encode(model))
        #expect(back == model && back.id.hasPrefix(FoundModels.idPrefix))
    }

    @Test("Ollama closed: the error says to open it")
    @MainActor func notRunning() {
        let model = FoundModel(name: "qwen3:8b", origin: "Ollama", source: .server(base: URL(string: "http://127.0.0.1:11434/v1")!, model: "qwen3:8b"), bytes: nil)
        let error = FoundModelProvider.explain(URLError(.cannotConnectToHost), model)
        #expect((error as? LocalizedError)?.errorDescription == "Ollama is not running. Open it, then ask again.")
    }
}
