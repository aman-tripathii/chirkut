import Foundation
import Testing
@testable import Assistant

/// A rebuilt Chirkut froze at launch behind a Keychain password dialog, reading the context.dev key
/// while making its tools (2026-12-11). Making them must not read any secret.
@Suite("No Keychain read at launch")
@MainActor
struct NoKeychainAtLaunchTests {
    /// @unchecked: only touched from this main-actor test and the closure it hands over, never at once.
    final class Counter: @unchecked Sendable { var reads = 0 }

    @Test("Building the web tools offers search from the key's presence and reads the key only when a search runs")
    func lazyWebKey() async {
        let counter = Counter()
        let tools = WebTools.all(hasKey: true, key: { counter.reads += 1; return "k" }, search: true, wikipedia: true,
                                 send: { _ in throw URLError(.notConnectedToInternet) })
        #expect(tools.map(\.spec.name).contains("web_search"))
        #expect(counter.reads == 0)
        _ = try? await tools.first { $0.spec.name == "web_search" }?.run(["query": "x"])
        #expect(counter.reads == 1)
        #expect(!WebTools.all(hasKey: false, key: { "k" }, search: true, wikipedia: false).contains { $0.spec.name == "web_search" })
    }

    @Test("A key that is not there is nil, not an error; the voice print stays out of the Keychain for now")
    func missingIsNil() throws {
        let store = KeychainStore(service: "app.chirkut.tests.\(UUID().uuidString)")
        #expect(try store.readChecked("nothing") == nil)
        #expect(!VoiceProfile.usesKeychain)
    }
}
