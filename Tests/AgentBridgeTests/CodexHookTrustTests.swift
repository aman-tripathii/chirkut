import Foundation
import Testing
@testable import AgentBridge

/// Golden hashes from the same recipe that matched five real trusted entries written by Codex
/// 0.169 on the owner's Mac (sorted compact JSON, SHA-256).
@Suite("Codex hook trust")
struct CodexHookTrustTests {
    private let command = "'/Users/me/bin/chirkut-hook' --agent codex"
    private let permissionHash = "sha256:32710875d5055e30e837692f6f5ef9ba35075f9b2a1ad8b044a4113aeea52acd"
    private let stopHash = "sha256:b082a661ac0fcee217d54f979787fdce7311e2e72ed0c68f811602b0304eca02"

    private var hooks: JSONValue {
        .object([
            "PermissionRequest": .array([.object([
                "matcher": .string("*"),
                "hooks": .array([.object(["type": .string("command"), "command": .string(command), "timeout": .number(600)])]),
            ])]),
            "Stop": .array([
                .object(["hooks": .array([.object(["type": .string("command"), "command": .string("say done")])])]),
                .object(["hooks": .array([.object(["type": .string("command"), "command": .string(command), "timeout": .number(10)])])]),
            ]),
        ])
    }

    @Test("Computes Codex's declaration hash")
    func hashes() {
        #expect(CodexHookTrust.hash(event: "permission_request", matcher: "*", command: command, timeout: 600) == permissionHash)
        #expect(CodexHookTrust.hash(event: "stop", matcher: nil, command: command, timeout: 10) == stopHash)
        #expect(CodexHookTrust.hash(event: "permission_request", matcher: "*", command: command, timeout: 600,
                                    statusMessage: "Waiting for your answer in Chirkut (notch)")
                == "sha256:f57b0f86ff298ebae2f24734111f041735ab4fe937254fec66a8cf4f7dcfd2eb")
    }

    @Test("Trusted only when every Chirkut entry's hash is recorded; the user's own hooks are ignored")
    func status() {
        let path = "/Users/me/.codex/hooks.json"
        let both = """
        model = "x"

        [hooks.state."\(path):permission_request:0:0"]
        trusted_hash = "\(permissionHash)"

        [hooks.state."\(path):stop:1:0"]
        trusted_hash = "\(stopHash)"
        """
        #expect(CodexHookTrust.status(hooks: hooks, hooksPath: path, config: both) == .trusted)

        let one = """
        [hooks.state."\(path):permission_request:0:0"]
        trusted_hash = "\(permissionHash)"
        """
        #expect(CodexHookTrust.status(hooks: hooks, hooksPath: path, config: one) == .needsReview(1))

        let changed = both.replacingOccurrences(of: stopHash, with: "sha256:old")
        #expect(CodexHookTrust.status(hooks: hooks, hooksPath: path, config: changed) == .needsReview(1))

        let disabled = both + "\nenabled = false\n"
        #expect(CodexHookTrust.status(hooks: hooks, hooksPath: path, config: disabled) == .needsReview(1))

        #expect(CodexHookTrust.status(hooks: .object([:]), hooksPath: path, config: both) == .notInstalled)
    }
}
