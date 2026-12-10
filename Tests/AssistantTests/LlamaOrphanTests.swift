import Darwin
import Testing
@testable import Assistant

/// Model servers left running after Chirkut died, two days old (2026-12-10).
@Suite("Orphaned model servers")
@MainActor
struct LlamaOrphanTests {
    let ours = "/Users/a/Documents/chirkut/dist/Chirkut.app/Contents/Resources/llama/llama-server"

    @Test("Chirkut's own server whose parent is gone is stopped")
    func orphan() {
        #expect(LlamaServer.isChirkutOrphan(name: "llama-server", path: ours, parent: 1))
        #expect(LlamaServer.isChirkutOrphan(name: "llama-server", path: "/Applications/Chirkut.app/Contents/Resources/llama/llama-server", parent: 1))
    }

    @Test("Never: a server a running Chirkut owns, someone else's llama-server, or another program")
    func others() {
        #expect(!LlamaServer.isChirkutOrphan(name: "llama-server", path: ours, parent: 4242))
        #expect(!LlamaServer.isChirkutOrphan(name: "llama-server", path: "/opt/homebrew/bin/llama-server", parent: 1))
        #expect(!LlamaServer.isChirkutOrphan(name: "llama-server", path: "/Applications/Ollama.app/Contents/Resources/llama/llama-server", parent: 1))
        #expect(!LlamaServer.isChirkutOrphan(name: "Chirkut", path: ours, parent: 1))
        #expect(!LlamaServer.isChirkutOrphan(name: "llama-server", path: nil, parent: 1))
        #expect(!LlamaServer.isChirkutOrphan(name: nil, path: ours, parent: nil))
    }

    @Test("The process list works on this Mac and finds this test itself")
    func listing() {
        let me = getpid()
        #expect(LlamaServer.allProcesses().contains(me))
        #expect(LlamaServer.executablePath(me) != nil && LlamaServer.parentOf(me) != nil)
    }
}
