import Foundation
import Testing
@testable import Assistant

@Suite("KeychainStore")
struct KeychainStoreTests {
    @Test("Save, read, replace and delete under a throwaway service")
    func roundTrip() throws {
        let store = KeychainStore(service: "app.chirkut.tests.\(UUID().uuidString)")
        defer { try? store.delete("anthropic") }
        #expect(store.read("anthropic") == nil)
        #expect(!store.contains("anthropic"))
        try store.save("first", for: "anthropic")
        #expect(store.read("anthropic") == "first")
        #expect(store.contains("anthropic"))
        try store.save("second", for: "anthropic")
        #expect(store.read("anthropic") == "second")
        try store.delete("anthropic")
        #expect(store.read("anthropic") == nil)
        try store.delete("anthropic") // deleting nothing is fine
    }
}

