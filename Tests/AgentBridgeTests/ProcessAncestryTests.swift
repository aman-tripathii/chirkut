import Darwin
import Foundation
import Testing
@testable import AgentBridge

@Suite("ProcessAncestry")
struct ProcessAncestryTests {
    @Test("The agent is the first non-shell above the hook")
    func agentPID() {
        let terminal = HookOrigin(chain: [
            .init(pid: 900, name: "chirkut-hook"), .init(pid: 899, name: "sh"),
            .init(pid: 800, name: "claude"), .init(pid: 700, name: "-zsh"),
            .init(pid: 600, name: "login"), .init(pid: 500, name: "Terminal"),
        ])
        #expect(terminal.agentPID == 800)

        let direct = HookOrigin(chain: [.init(pid: 900, name: "chirkut-hook"), .init(pid: 800, name: "node")])
        #expect(direct.agentPID == 800)

        let onlyShells = HookOrigin(chain: [.init(pid: 900, name: "chirkut-hook"), .init(pid: 899, name: "bash")])
        #expect(onlyShells.agentPID == nil)
        #expect(HookOrigin(chain: []).agentPID == nil)
    }

    @Test("The kernel chain starts at the given process and climbs to its parent")
    func realChain() throws {
        let chain = ProcessAncestry.chain(from: getpid())
        let first = try #require(chain.first)
        #expect(first.pid == getpid())
        #expect(!first.name.isEmpty)
        #expect(chain.count >= 2)
        #expect(chain[1].pid == getppid())
    }

    @Test("A process that exited is not alive; this one is")
    func liveness() throws {
        #expect(ProcessAncestry.isAlive(getpid()))
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try process.run()
        process.waitUntilExit()
        #expect(!ProcessAncestry.isAlive(process.processIdentifier))
    }

    @Test("A missing pid has no info")
    func missing() {
        #expect(ProcessAncestry.info(-1) == nil)
        #expect(ProcessAncestry.chain(from: -1).isEmpty)
    }
}
