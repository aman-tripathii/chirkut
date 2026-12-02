import Darwin
import Foundation
import Synchronization
import Testing
@testable import AgentBridge

/// End-to-end tests of the hook channel over a real Unix socket in a private temp directory.
@Suite("HookServer + HookClient")
struct HookServerTests {
    /// A fresh socket path per test, short enough for sockaddr_un.
    private func makeSocketURL() -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("ck-\(UUID().uuidString.prefix(8))", isDirectory: true)
        return base.appendingPathComponent("run/hook.sock")
    }

    private func cleanUp(_ socketURL: URL) {
        try? FileManager.default.removeItem(at: socketURL.deletingLastPathComponent().deletingLastPathComponent())
    }

    private let permissionRequest = Data(#"""
    {"session_id":"s","hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{"command":"ls"}}
    """#.utf8)

    private func exchange(_ payload: Data, _ socketURL: URL, timeout: TimeInterval = 5) async -> Data? {
        await Task.detached { HookClient.exchange(payload: payload, socketURL: socketURL, timeout: timeout) }.value
    }

    private func mode(_ path: String) -> mode_t {
        var info = stat()
        lstat(path, &info)
        return info.st_mode & 0o777
    }

    @Test("A decision travels back byte for byte")
    func roundTrip() async throws {
        let socket = makeSocketURL()
        defer { cleanUp(socket) }
        let server = HookServer(socketURL: socket) { envelope in
            envelope.toolName == "Bash" ? .allowPermission() : nil
        }
        try server.start()
        defer { server.stop() }

        let reply = await exchange(permissionRequest, socket)
        #expect(reply == (try HookDecision.allowPermission().encoded()))
    }

    @Test("No decision means no output")
    func noDecision() async throws {
        let socket = makeSocketURL()
        defer { cleanUp(socket) }
        let server = HookServer(socketURL: socket) { _ in nil }
        try server.start()
        defer { server.stop() }

        #expect(await exchange(permissionRequest, socket) == nil)
    }

    @Test("Directory is 0700 and socket is 0600")
    func permissions() throws {
        let socket = makeSocketURL()
        defer { cleanUp(socket) }
        let server = HookServer(socketURL: socket) { _ in nil }
        try server.start()
        defer { server.stop() }

        #expect(mode(socket.deletingLastPathComponent().path) == 0o700)
        #expect(mode(socket.path) == 0o600)
    }

    @Test("A loose existing directory is tightened to 0700")
    func tightensDirectory() throws {
        let socket = makeSocketURL()
        defer { cleanUp(socket) }
        let directory = socket.deletingLastPathComponent().path
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755]
        )
        #expect(mode(directory) == 0o755)

        let server = HookServer(socketURL: socket) { _ in nil }
        try server.start()
        defer { server.stop() }
        #expect(mode(directory) == 0o700)
    }

    @Test("A symlink in place of the directory is refused")
    func refusesSymlink() throws {
        let socket = makeSocketURL()
        defer { cleanUp(socket) }
        let parent = socket.deletingLastPathComponent().deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let elsewhere = parent.appendingPathComponent("elsewhere")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: socket.deletingLastPathComponent(), withDestinationURL: elsewhere
        )

        let server = HookServer(socketURL: socket) { _ in nil }
        #expect(throws: HookServer.StartError.directoryNotPrivate) { try server.start() }
    }

    @Test("With no server running the client returns nothing, quickly")
    func noServer() async throws {
        let socket = makeSocketURL()
        defer { cleanUp(socket) }
        try FileManager.default.createDirectory(
            at: socket.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let started = Date()
        #expect(await exchange(permissionRequest, socket) == nil)
        #expect(Date().timeIntervalSince(started) < 1)
    }

    @Test("The client refuses a socket whose directory others can access")
    func clientRefusesLooseDirectory() async throws {
        let socket = makeSocketURL()
        defer { cleanUp(socket) }
        let calls = Counter()
        let server = HookServer(socketURL: socket) { _ in
            calls.increment()
            return .allowPermission()
        }
        try server.start()
        defer { server.stop() }

        chmod(socket.deletingLastPathComponent().path, 0o755)
        #expect(await exchange(permissionRequest, socket) == nil)
        #expect(calls.value == 0)
    }

    @Test("A connection from an unexpected uid is closed without asking the handler")
    func rejectsOtherUID() async throws {
        let socket = makeSocketURL()
        defer { cleanUp(socket) }
        let calls = Counter()
        let server = HookServer(socketURL: socket, expectedUID: getuid() &+ 1) { _ in
            calls.increment()
            return .allowPermission()
        }
        try server.start()
        defer { server.stop() }

        #expect(await exchange(permissionRequest, socket) == nil)
        #expect(calls.value == 0)
    }

    @Test("A payload that is not a hook event never reaches the handler")
    func rejectsGarbage() async throws {
        let socket = makeSocketURL()
        defer { cleanUp(socket) }
        let calls = Counter()
        let server = HookServer(socketURL: socket) { _ in
            calls.increment()
            return .allowPermission()
        }
        try server.start()
        defer { server.stop() }

        #expect(await exchange(Data("not json".utf8), socket) == nil)
        #expect(await exchange(Data(#"{"hello":"world"}"#.utf8), socket) == nil)
        #expect(calls.value == 0)
    }

    @Test("A payload over the size cap is dropped")
    func rejectsOversized() async throws {
        let socket = makeSocketURL()
        defer { cleanUp(socket) }
        let server = HookServer(socketURL: socket, maxPayloadBytes: 64) { _ in .allowPermission() }
        try server.start()
        defer { server.stop() }

        #expect(await exchange(permissionRequest, socket) == nil)
    }

    @Test("A slow decision turns into no decision when the server's timeout passes")
    func serverTimeout() async throws {
        let socket = makeSocketURL()
        defer { cleanUp(socket) }
        let server = HookServer(socketURL: socket, pendingTimeout: 0.3) { _ in
            try? await Task.sleep(for: .seconds(10))
            return .allowPermission()
        }
        try server.start()
        defer { server.stop() }

        let started = Date()
        #expect(await exchange(permissionRequest, socket, timeout: 5) == nil)
        #expect(Date().timeIntervalSince(started) < 3)
    }

    @Test("The client gives up on its own timeout")
    func clientTimeout() async throws {
        let socket = makeSocketURL()
        defer { cleanUp(socket) }
        let server = HookServer(socketURL: socket, pendingTimeout: 30) { _ in
            try? await Task.sleep(for: .seconds(10))
            return .allowPermission()
        }
        try server.start()
        defer { server.stop() }

        let started = Date()
        #expect(await exchange(permissionRequest, socket, timeout: 0.3) == nil)
        #expect(Date().timeIntervalSince(started) < 3)
    }

    @Test("Two sessions waiting at once each get their own answer")
    func concurrent() async throws {
        let socket = makeSocketURL()
        defer { cleanUp(socket) }
        let server = HookServer(socketURL: socket) { envelope in
            try? await Task.sleep(for: .milliseconds(200))
            return envelope.sessionID == "a" ? .allowPermission() : .denyPermission(message: "no")
        }
        try server.start()
        defer { server.stop() }

        let a = Data(#"{"session_id":"a","hook_event_name":"PermissionRequest"}"#.utf8)
        let b = Data(#"{"session_id":"b","hook_event_name":"PermissionRequest"}"#.utf8)
        async let replyA = exchange(a, socket)
        async let replyB = exchange(b, socket)
        let (ra, rb) = await (replyA, replyB)
        #expect(ra == (try HookDecision.allowPermission().encoded()))
        #expect(rb == (try HookDecision.denyPermission(message: "no").encoded()))
    }

    @Test("The server attaches the caller's parent chain, read from the socket, to the event")
    func origin() async throws {
        let socket = makeSocketURL()
        defer { cleanUp(socket) }
        let seen = OriginBox()
        let server = HookServer(socketURL: socket) { envelope in
            seen.set(envelope.origin)
            return nil
        }
        try server.start()
        defer { server.stop() }

        _ = await exchange(permissionRequest, socket)
        // The client runs in this test process, so the chain starts here.
        let origin = try #require(seen.value)
        #expect(origin.chain.first?.pid == getpid())
        #expect(origin.chain.count >= 2)
    }

    @Test("Stopping removes the socket file")
    func stopRemovesSocket() throws {
        let socket = makeSocketURL()
        defer { cleanUp(socket) }
        let server = HookServer(socketURL: socket) { _ in nil }
        try server.start()
        #expect(FileManager.default.fileExists(atPath: socket.path))
        server.stop()
        #expect(!FileManager.default.fileExists(atPath: socket.path))
    }
}

/// A thread-safe holder for the origin a handler saw.
final class OriginBox: Sendable {
    private let stored = Mutex<HookOrigin?>(nil)
    func set(_ origin: HookOrigin?) { stored.withLock { $0 = origin } }
    var value: HookOrigin? { stored.withLock { $0 } }
}

/// A thread-safe call counter for handler closures.
final class Counter: Sendable {
    private let count = Mutex(0)
    func increment() { count.withLock { $0 += 1 } }
    var value: Int { count.withLock { $0 } }
}
