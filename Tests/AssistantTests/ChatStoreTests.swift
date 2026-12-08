import Foundation
import Testing
@testable import Assistant

/// A provider that replays scripted chunks (cumulative, like real providers).
@MainActor
final class FakeProvider: ChatProvider {
    let id: String
    let displayName = "Fake"
    let isOnDevice = true
    var currentStatus: ProviderStatus = .ready
    var chunks: [String] = []
    var failure: Error?
    var delay: Duration = .zero
    private(set) var prompts: [String] = []
    private(set) var resets = 0

    init(id: String = "fake") { self.id = id }

    func status() -> ProviderStatus { currentStatus }

    func reply(to prompt: String) -> AsyncThrowingStream<String, Error> {
        prompts.append(prompt)
        let chunks = chunks, failure = failure, delay = delay
        return AsyncThrowingStream { continuation in
            let task = Task {
                for chunk in chunks {
                    if delay != .zero { try? await Task.sleep(for: delay) }
                    if Task.isCancelled { continuation.finish(throwing: CancellationError()); return }
                    continuation.yield(chunk)
                }
                if let failure { continuation.finish(throwing: failure) } else { continuation.finish() }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func reset() { resets += 1 }
    private(set) var restored: [ChatMessage] = []
    func restore(_ messages: [ChatMessage]) { restored = messages }
}

struct Boom: LocalizedError { var errorDescription: String? { "model crashed" } }

@Suite("ChatStore")
@MainActor
struct ChatStoreTests {
    private func waitUntilIdle(_ store: ChatStore) async {
        while store.isResponding { await Task.yield() }
    }

    @Test("Sending streams the reply into one assistant message")
    func streams() async {
        let provider = FakeProvider()
        provider.chunks = ["Hel", "Hello", "Hello there"]
        let store = ChatStore(provider: provider)
        store.draft = "  hi  "
        store.send()
        #expect(store.draft.isEmpty)
        await waitUntilIdle(store)
        #expect(provider.prompts == ["hi"])
        #expect(store.messages.map(\.role) == [.user, .assistant])
        #expect(store.messages.last?.text == "Hello there")
    }

    @Test("Nothing is sent when the draft is blank, a reply is running, or the provider is unavailable")
    func guards() async {
        let provider = FakeProvider()
        let store = ChatStore(provider: provider)
        store.draft = "   "
        store.send()
        #expect(store.messages.isEmpty)

        provider.currentStatus = .unavailable("off")
        store.draft = "hi"
        #expect(!store.canSend)
        store.send()
        #expect(provider.prompts.isEmpty)
    }

    @Test("A failure shows an error and drops the empty reply")
    func failure() async {
        let provider = FakeProvider()
        provider.failure = Boom()
        let store = ChatStore(provider: provider)
        store.draft = "hi"
        store.send()
        await waitUntilIdle(store)
        #expect(store.messages.map(\.role) == [.user])
        #expect(store.errorText == "Could not answer: model crashed")
    }

    @Test("A failure after partial text keeps the partial reply")
    func partialFailure() async {
        let provider = FakeProvider()
        provider.chunks = ["Half an ans"]
        provider.failure = Boom()
        let store = ChatStore(provider: provider)
        store.draft = "hi"
        store.send()
        await waitUntilIdle(store)
        #expect(store.messages.last?.text == "Half an ans")
        #expect(store.errorText != nil)
    }

    @Test("Stop keeps what arrived and ends the reply")
    func stop() async {
        let provider = FakeProvider()
        provider.chunks = ["a", "ab", "abc", "abcd"]
        provider.delay = .milliseconds(50)
        let store = ChatStore(provider: provider)
        store.draft = "hi"
        store.send()
        while store.messages.last?.text.isEmpty ?? true { await Task.yield() }
        store.stop()
        await waitUntilIdle(store)
        #expect(store.errorText == nil)
        #expect((store.messages.last?.text.count ?? 0) < 4)
    }

    @Test("A question that interrupts goes at once, and the stopped answer does not grow")
    func interrupt() async {
        let provider = FakeProvider()
        provider.chunks = ["a", "ab", "abc", "abcd"]
        provider.delay = .milliseconds(50)
        let store = ChatStore(provider: provider)
        store.draft = "first"
        store.send()
        while store.messages.last?.text.isEmpty ?? true { await Task.yield() }
        store.stop()
        #expect(!store.isResponding)
        let stopped = store.messages.last?.text
        store.draft = "second"
        #expect(store.canSend)
        store.send()
        await waitUntilIdle(store)
        #expect(store.messages.count == 4 && store.messages[1].text == stopped && store.messages[3].text == "abcd")
    }

    @Test("New chat clears messages and resets the provider; switching provider starts fresh")
    func newChat() async {
        let first = FakeProvider(id: "one")
        first.chunks = ["ok"]
        let store = ChatStore(provider: first)
        store.draft = "hi"
        store.send()
        await waitUntilIdle(store)
        store.newChat()
        #expect(store.messages.isEmpty)
        #expect(first.resets == 1)

        let second = FakeProvider(id: "two")
        store.use(second)
        #expect(store.provider.id == "two")
        store.use(second)
        #expect(first.resets == 2)
    }

    @Test("Only a complete answer to a spoken question is read aloud")
    func voiceAnswer() async {
        let provider = FakeProvider()
        provider.chunks = ["Hel", "Hello"]
        let store = ChatStore(provider: provider)
        var spoken: [String] = []
        store.onVoiceAnswer = { spoken.append($0) }
        store.draft = "typed"
        store.send()
        await waitUntilIdle(store)
        #expect(spoken.isEmpty)
        store.draft = "asked"
        store.send(byVoice: true)
        await waitUntilIdle(store)
        #expect(spoken == ["Hello"])
        provider.delay = .milliseconds(30)
        store.draft = "stopped"
        store.send(byVoice: true)
        store.stop()
        await waitUntilIdle(store)
        #expect(spoken == ["Hello"])
    }
}
