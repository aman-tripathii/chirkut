import Darwin
import Foundation
import Synchronization

/// The app side of the hook channel: a Unix socket that receives one hook event per connection,
/// asks `handler` for a decision, and writes it back.
///
/// Security (CLAUDE.md rules 2 and 3, docs/ARCHITECTURE.md "Hook channel"):
/// - the socket directory is created 0700, tightened to 0700 if looser, and refused if it is not
///   a real directory owned by us;
/// - the socket is 0600;
/// - every connection's peer uid is checked with `getpeereid`; anything else is closed unread;
/// - payloads are size-capped and must arrive within `readTimeout`;
/// - a decision not reached within `pendingTimeout` becomes "no decision".
///
/// "No decision" means closing the connection without writing, so `chirkut-hook` prints nothing
/// and the agent shows its own prompt.
public final class HookServer: @unchecked Sendable {
    // @unchecked: the mutable state (`listenFD`, `source`) is only touched on `queue`. Everything
    // else is immutable after init.

    /// Decides one hook event. Return nil for "no decision". Must honour task cancellation: the
    /// server cancels the call when `pendingTimeout` passes.
    public typealias Handler = @Sendable (HookEnvelope) async -> HookDecision?

    public enum StartError: Error, Equatable {
        case pathTooLong
        case directoryNotPrivate
        case system(call: String, errno: Int32)
    }

    public let socketURL: URL
    private let expectedUID: uid_t
    private let pendingTimeout: TimeInterval
    private let readTimeout: TimeInterval
    private let maxPayloadBytes: Int
    private let handler: Handler

    private let queue = DispatchQueue(label: "app.chirkut.hook-server")
    private var listenFD: Int32 = -1
    private var source: DispatchSourceRead?

    public init(
        socketURL: URL = SocketLocation.socket(),
        expectedUID: uid_t = getuid(),
        pendingTimeout: TimeInterval = 540,
        readTimeout: TimeInterval = 5,
        maxPayloadBytes: Int = 8 << 20,
        handler: @escaping Handler
    ) {
        self.socketURL = socketURL
        self.expectedUID = expectedUID
        self.pendingTimeout = pendingTimeout
        self.readTimeout = readTimeout
        self.maxPayloadBytes = maxPayloadBytes
        self.handler = handler
    }

    deinit {
        source?.cancel()
    }

    public func start() throws {
        try queue.sync { try startOnQueue() }
    }

    public func stop() {
        queue.sync {
            guard let source else { return }
            source.cancel()
            self.source = nil
            listenFD = -1
            unlink(socketURL.path)
        }
    }

    // MARK: - Setup

    private func startOnQueue() throws {
        guard source == nil else { return }
        try Self.prepareDirectory(socketURL.deletingLastPathComponent().path)

        let path = socketURL.path
        guard var address = SocketIO.address(for: path) else { throw StartError.pathTooLong }

        // A stale socket from a previous run. The directory is ours and 0700, so no other user
        // can have placed anything here.
        unlink(path)

        let fd = SocketIO.makeSocket()
        guard fd >= 0 else { throw StartError.system(call: "socket", errno: errno) }

        let bound = SocketIO.withSockaddr(&address) { bind(fd, $0, $1) }
        guard bound == 0 else {
            let code = errno
            close(fd)
            throw StartError.system(call: "bind", errno: code)
        }
        guard chmod(path, SocketLocation.socketMode) == 0 else {
            let code = errno
            close(fd)
            unlink(path)
            throw StartError.system(call: "chmod", errno: code)
        }
        guard listen(fd, 16) == 0 else {
            let code = errno
            close(fd)
            unlink(path)
            throw StartError.system(call: "listen", errno: code)
        }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)

        listenFD = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptAll() }
        source.setCancelHandler { close(fd) }
        self.source = source
        source.resume()
    }

    /// Creates the directory 0700, or tightens an existing one. Refuses a symlink, a non-directory,
    /// or a directory owned by someone else.
    package static func prepareDirectory(_ path: String) throws {
        do {
            try FileManager.default.createDirectory(
                atPath: path,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: Int(SocketLocation.directoryMode)]
            )
        } catch {
            throw StartError.system(call: "mkdir", errno: errno)
        }

        var info = stat()
        guard lstat(path, &info) == 0 else { throw StartError.system(call: "lstat", errno: errno) }
        guard (info.st_mode & S_IFMT) == S_IFDIR, info.st_uid == getuid() else {
            throw StartError.directoryNotPrivate
        }
        if info.st_mode & 0o777 != SocketLocation.directoryMode {
            guard chmod(path, SocketLocation.directoryMode) == 0 else {
                throw StartError.system(call: "chmod", errno: errno)
            }
        }
    }

    // MARK: - Connections

    private func acceptAll() {
        while true {
            let client = accept(listenFD, nil, nil)
            if client < 0 { return } // EAGAIN: nothing more to accept right now

            var on: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            SocketIO.setBlocking(client)

            var uid = uid_t()
            var gid = gid_t()
            guard getpeereid(client, &uid, &gid) == 0, uid == expectedUID else {
                close(client)
                continue
            }
            serve(client, origin: Self.origin(of: client), peer: Self.peerPID(of: client))
        }
    }

    /// The connecting process (the `chirkut-hook` instance), or nil if the kernel will not say.
    static func peerPID(of fd: Int32) -> pid_t? {
        var pid: pid_t = 0
        var size = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0, pid > 0 else { return nil }
        return pid
    }

    /// Whether `pid` still exists. EPERM means it exists but belongs to someone else.
    static func isAlive(_ pid: pid_t) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    /// How often a waiting request checks that its hook is still there.
    static let peerCheckInterval: Duration = .milliseconds(500)

    /// The connecting process's parent chain, read now while it is still alive. Nil if the kernel
    /// will not say (the call is still served, just without an origin).
    static func origin(of fd: Int32) -> HookOrigin? {
        var pid: pid_t = 0
        var size = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0, pid > 0 else { return nil }
        let chain = ProcessAncestry.chain(from: pid)
        return chain.isEmpty ? nil : HookOrigin(chain: chain)
    }

    private func serve(_ fd: Int32, origin: HookOrigin?, peer: pid_t?) {
        let deadline = Date().addingTimeInterval(readTimeout)
        let limit = maxPayloadBytes
        let handler = handler
        let pendingTimeout = pendingTimeout

        DispatchQueue.global(qos: .userInitiated).async {
            guard let payload = SocketIO.readToEnd(fd, limit: limit, until: deadline),
                  var envelope = try? JSONDecoder().decode(HookEnvelope.self, from: payload)
            else {
                close(fd)
                return
            }
            envelope.origin = origin
            Task {
                // The agent ends the hook process when the user answers in the terminal or editor
                // (or gives up): the card closes at once instead of waiting for later events.
                let decision = await Self.decide(envelope, handler: handler, timeout: pendingTimeout,
                                                 peerGone: { peer.map { !Self.isAlive($0) } ?? false })
                if let decision, let bytes = try? decision.encoded() {
                    _ = SocketIO.writeAll(fd, bytes)
                }
                close(fd)
            }
        }
    }

    /// Runs `handler`, returning nil if it has not answered within `timeout`.
    static func decide(
        _ envelope: HookEnvelope,
        handler: @escaping Handler,
        timeout: TimeInterval,
        peerGone: @escaping @Sendable () -> Bool = { false }
    ) async -> HookDecision? {
        await withCheckedContinuation { continuation in
            let once = Once()
            let work = Task { await handler(envelope) }
            let timer = Task {
                try? await Task.sleep(for: .seconds(timeout))
                guard !Task.isCancelled else { return }
                work.cancel()
                once.run { continuation.resume(returning: nil) }
            }
            let watcher = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: peerCheckInterval)
                    if peerGone() {
                        work.cancel()
                        once.run { continuation.resume(returning: nil) }
                        return
                    }
                }
            }
            Task {
                let decision = await work.value
                timer.cancel()
                watcher.cancel()
                once.run { continuation.resume(returning: decision) }
            }
        }
    }
}

/// Runs a closure at most once across threads.
final class Once: Sendable {
    private let done = Mutex(false)

    func run(_ body: () -> Void) {
        let first = done.withLock { done -> Bool in
            if done { return false }
            done = true
            return true
        }
        if first { body() }
    }
}
