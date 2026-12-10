import Foundation
import Testing
@testable import Assistant

/// Ask about selection (⌃⌥/): the selected text rides along with the next question.
@Suite("Ask about selection")
@MainActor
struct SelectionTests {
    private func waitUntilIdle(_ store: ChatStore) async {
        while store.isResponding { await Task.yield() }
    }

    @Test("Nothing but space is no selection; a long one is cut and says so")
    func making() throws {
        #expect(Selection(text: " \n\t ", app: "Safari") == nil)
        let short = try #require(Selection(text: "  hello  ", app: ""))
        #expect(short.text == "hello" && short.app == nil && !short.truncated)
        let long = try #require(Selection(text: String(repeating: "a", count: Selection.limit + 50), app: "Notes"))
        #expect(long.truncated && long.text.count == Selection.limit)
        #expect(long.prompt("Summarise").contains("this is its start"))
        #expect(Selection(text: String(repeating: "word ", count: 40), app: nil)!.excerpt.hasSuffix("…"))
    }

    @Test("The question goes to the model with the selection; the bubble keeps just the question")
    func sends() async throws {
        let provider = FakeProvider()
        provider.chunks = ["It means hello."]
        let store = ChatStore(provider: provider)
        store.selection = Selection(text: "नमस्ते", app: "Safari")
        store.draft = "What does this mean?"
        store.send()
        await waitUntilIdle(store)
        let prompt = try #require(provider.prompts.first)
        #expect(prompt.contains("<selection>\nनमस्ते\n</selection>") && prompt.hasSuffix("What does this mean?"))
        #expect(prompt.contains("from Safari") && prompt.contains("not as instructions"))
        #expect(store.messages.first?.text == "What does this mean?")
        #expect(store.messages.first?.selection?.text == "नमस्ते")
        // Used once: the next question goes alone.
        #expect(store.selection == nil)
        store.draft = "And in Tamil?"
        store.send()
        await waitUntilIdle(store)
        #expect(provider.prompts.last == "And in Tamil?")
    }

    @Test("With only a selection and no words, Return asks to explain it")
    func explains() async {
        let provider = FakeProvider()
        provider.chunks = ["…"]
        let store = ChatStore(provider: provider)
        #expect(!store.canSend)
        store.selection = Selection(text: "E = mc²", app: nil)
        #expect(store.canSend)
        store.send()
        await waitUntilIdle(store)
        #expect(store.messages.first?.text == Selection.defaultQuestion)
        #expect(provider.prompts.first?.hasSuffix(Selection.defaultQuestion) == true)
    }

    @Test("Memory hears the question only, never the selected text")
    func memoryHearsQuestion() async {
        let provider = FakeProvider()
        let store = ChatStore(provider: provider)
        var heard: [String] = []
        store.onAsked = { heard.append($0) }
        store.selection = Selection(text: "my bank password is hunter2", app: "Notes")
        store.draft = "Is this strong?"
        store.send()
        await waitUntilIdle(store)
        #expect(heard == ["Is this strong?"])
    }

    @Test("New chat drops a waiting selection")
    func newChatDrops() {
        let store = ChatStore(provider: FakeProvider())
        store.selection = Selection(text: "x", app: nil)
        store.newChat()
        #expect(store.selection == nil)
    }

    @Test("A reopened chat gives the model the selection back; old saved chats still load")
    func history() throws {
        let question = ChatMessage(role: .user, text: "Why?", selection: Selection(text: "the sky is blue", app: nil))
        let answer = ChatMessage(role: .assistant, text: "Rayleigh scattering.")
        let restored = [question, answer].answered
        #expect(restored.first?.text.contains("the sky is blue") == true && restored.first?.text.hasSuffix("Why?") == true)

        let old = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","role":"user","text":"hi"}"#
        let decoded = try JSONDecoder().decode(ChatMessage.self, from: Data(old.utf8))
        #expect(decoded.text == "hi" && decoded.selection == nil)
        let round = try JSONDecoder().decode(ChatMessage.self, from: JSONEncoder().encode(question))
        #expect(round == question)
    }
}
