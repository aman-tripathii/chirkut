import Foundation
import Testing
@testable import Assistant

@Suite("On-device model server")
@MainActor
struct LlamaServerTests {
    @Test("Listens on loopback only, behind a key, without the web UI, thinking off")
    func arguments() {
        let args = LlamaServer.arguments(model: "/m/q.gguf", port: 4242, key: "k")
        func value(_ flag: String) -> String? { args.firstIndex(of: flag).map { args[$0 + 1] } }
        #expect(value("--host") == "127.0.0.1")
        #expect(value("--port") == "4242")
        #expect(value("--api-key") == "k")
        #expect(value("--reasoning") == "off")
        #expect(args.contains("--no-webui"))
    }

    @Test("A free port is a real loopback port; keys are long and different")
    func portAndKey() throws {
        let port = try LlamaServer.freePort()
        #expect((1024...65535).contains(port))
        let a = LlamaServer.randomKey(), b = LlamaServer.randomKey()
        #expect(a.count == 64 && a != b)
    }

    @Test("A model that is not downloaded says where to get it")
    func notDownloaded() {
        let model = CatalogModel(id: "missing", name: "Missing", maker: "x", repo: "x/y", file: "none.gguf",
                                 sizeBytes: 1, sha256: "0", license: "Apache-2.0", summary: "")
        let store = ModelStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("ck-none-\(UUID().uuidString.prefix(6))"))
        guard case .unavailable(let reason) = LocalModelProvider(model: model, store: store).status() else {
            Issue.record("expected unavailable"); return
        }
        #expect(reason.contains("Download Missing"))
    }

    @Test("llama.cpp variables in the user's environment never reach the server")
    func environment() {
        #expect(LlamaServer.environment(from: ["PATH": "/bin", "LLAMA_ARG_TOOLS": "all"]) == ["PATH": "/bin"])
    }

    @Test("The engine check says whether it starts")
    func check() async {
        #expect(await LlamaServer.version(of: URL(fileURLWithPath: "/usr/bin/true")) == "works")
        #expect(await LlamaServer.version(of: URL(fileURLWithPath: "/usr/bin/false")) == "stopped with code 1")
        #expect(await LlamaServer.version(of: URL(fileURLWithPath: "/nope")) == "does not start")
    }
}
