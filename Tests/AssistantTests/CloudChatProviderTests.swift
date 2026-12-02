import Foundation
import Testing
@testable import Assistant

@Suite("CloudChatProvider status")
@MainActor
struct CloudChatProviderStatusTests {
    @Test("Not ready without a key; Anthropic has a default model, others need a pick")
    func status() throws {
        let store = KeychainStore(service: "app.chirkut.tests.\(UUID().uuidString)")
        defer {
            try? store.delete("anthropic")
            try? store.delete("openAI")
        }
        let claude = CloudChatProvider(service: .anthropic, model: nil, keychain: store)
        #expect(!claude.status().isReady)
        try store.save("k", for: "anthropic")
        #expect(claude.status() == .ready)
        #expect(claude.model == "claude-opus-5-5")

        try store.save("k", for: "openAI")
        let openAI = CloudChatProvider(service: .openAI, model: nil, keychain: store)
        #expect(!openAI.status().isReady)
    }
}
