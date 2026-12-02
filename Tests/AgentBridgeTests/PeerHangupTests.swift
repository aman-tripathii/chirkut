import Darwin
import Foundation
import Testing
@testable import AgentBridge

/// Why Chirkut watches the hook's process instead of its socket: on macOS a Unix socket whose
/// peer only shut down its sending side (what `chirkut-hook` does while it waits) already
/// reports POLLHUP, exactly like one whose peer exited. poll cannot tell them apart.
@Suite("Hook hang-up")
struct PeerHangupTests {
    @Test("A half-closed peer already reports POLLHUP on macOS")
    func halfCloseLooksLikeHangup() {
        var fds: [Int32] = [0, 0]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
        defer { close(fds[0]); close(fds[1]) }
        shutdown(fds[1], SHUT_WR)
        var entry = pollfd(fd: fds[0], events: Int16(POLLIN), revents: 0)
        _ = poll(&entry, 1, 0)
        #expect(entry.revents & Int16(POLLHUP) != 0)
    }

    @Test("A live process is alive; a finished one is not")
    func processLiveness() async throws {
        #expect(HookServer.isAlive(getpid()))
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try process.run()
        process.waitUntilExit()
        #expect(!HookServer.isAlive(process.processIdentifier))
    }
}
