import Foundation
import Testing
@testable import Assistant

@Suite("Chat history")
@MainActor
struct ChatHistoryTests {
    private func temporary() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("chats-\(UUID().uuidString)") }
    private func ask(_ store: ChatStore, _ text: String) async {
        store.draft = text
        store.send()
        while store.isResponding { await Task.yield() }
    }

    @Test("A chat is saved privately, reopened after a restart, and continued in the same file")
    func reopen() async throws {
        let folder = temporary()
        defer { try? FileManager.default.removeItem(at: folder) }
        let provider = FakeProvider()
        provider.chunks = ["✓ Checking the time\n\nIt is noon"]
        let store = ChatStore(provider: provider, archive: ChatArchive(folder: folder))
        await ask(store, "What time is it?")
        store.newChat()
        await ask(store, "Second")
        #expect(store.history.map(\.title) == ["Second", "What time is it?"])
        let file = try #require(FileManager.default.contentsOfDirectory(atPath: folder.path).first)
        let mode = try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(file).path)[.posixPermissions] as? Int
        #expect(mode == 0o600)

        let fresh = FakeProvider()
        fresh.chunks = ["Later"]
        let later = ChatStore(provider: fresh, archive: ChatArchive(folder: folder))
        later.open(try #require(later.history.last?.id))
        #expect(later.messages.count == 2)
        #expect(fresh.restored.map(\.text) == ["What time is it?", "It is noon"], "the model gets the answer, not the step line")
        await ask(later, "And now?")
        #expect(later.history.count == 2 && later.history.first?.messages.count == 4)
    }

    @Test("Off saves nothing; failed questions are not kept for the model; delete removes the files")
    func offAndDelete() async throws {
        let folder = temporary()
        defer { try? FileManager.default.removeItem(at: folder) }
        let provider = FakeProvider()
        provider.chunks = ["ok"]
        let store = ChatStore(provider: provider, archive: ChatArchive(folder: folder), keepsHistory: false)
        await ask(store, "secret")
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        store.keepsHistory = true
        await ask(store, "kept")
        #expect(store.history.count == 1)
        store.deleteHistory()
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty && store.messages.isEmpty)
        let failed = [ChatMessage(role: .user, text: "lost"), ChatMessage(role: .user, text: "a"), ChatMessage(role: .assistant, text: "b")]
        #expect(failed.answered.map(\.text) == ["a", "b"])
    }

    @Test("A reply left behind by New chat does not end or mark the next one")
    func leftBehind() async {
        let provider = FakeProvider()
        provider.chunks = ["a", "ab", "abc"]
        provider.delay = .milliseconds(20)
        let store = ChatStore(provider: provider)
        store.draft = "one"
        store.send()
        store.newChat()
        store.draft = "two"
        store.send()
        try? await Task.sleep(for: .milliseconds(10))
        #expect(store.isResponding)
        while store.isResponding { await Task.yield() }
        #expect(store.messages.map(\.text) == ["two", "abc"])
        #expect(store.errorText == nil)
    }
}
