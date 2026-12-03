import AgentBridge
import Darwin
import Foundation

/// The app side of the browser channel: a Unix socket the native messaging host connects to.
/// One browser at a time (the newest connection wins). Requests go out as JSON lines with an id;
/// the extension answers with the same id.
///
/// Security, the same as the hook socket: the directory is 0700 and ours, the socket 0600, and a
/// connection from another user is closed unread. Chrome itself starts the host only for the
/// extension ID listed in the host manifest (`allowed_origins`).
public final class BrowserLink: @unchecked Sendable {
    // @unchecked: all mutable state is touched only on `queue`.

    public enum LinkError: LocalizedError, Equatable {
        case notConnected
        case timedOut
        case disconnected
        case browser(String)
        case badReply

        public var errorDescription: String? {
            switch self {
            case .notConnected: "The Chirkut browser extension is not connected. Install it and connect your browser in Settings, Assistant."
            case .timedOut: "The browser did not answer in time."
            case .disconnected: "The browser disconnected."
            case .browser(let message): message
            case .badReply: "The browser sent a reply Chirkut could not read."
            }
        }
    }

    public static let requestTimeout: TimeInterval = 15

    public let socketURL: URL
    private let queue = DispatchQueue(label: "app.chirkut.browser-link")
    private var listenSource: DispatchSourceRead?
    private var client: Int32 = -1
    private var clientSource: DispatchSourceRead?
    private var lines = LineReader()
    private var pending: [Int: CheckedContinuation<Data, Error>] = [:]
    private var nextID = 1
    private var browser: String?

    /// Called on the main queue when a browser connects or leaves.
    public var onChange: (@MainActor @Sendable () -> Void)?

    public init(socketURL: URL = BrowserSocket.url()) {
        self.socketURL = socketURL
    }

    /// The connected browser's name ("Chrome", "Brave"), or nil.
    public var connectedBrowser: String? { queue.sync { client >= 0 ? (browser ?? "Browser") : nil } }

    public func start() throws {
        try queue.sync {
            guard listenSource == nil else { return }
            try HookServer.prepareDirectory(socketURL.deletingLastPathComponent().path)
            let path = socketURL.path
            guard var address = SocketIO.address(for: path) else { throw HookServer.StartError.pathTooLong }
            unlink(path)
            let fd = SocketIO.makeSocket()
            guard fd >= 0 else { throw HookServer.StartError.system(call: "socket", errno: errno) }
            guard SocketIO.withSockaddr(&address, { bind(fd, $0, $1) }) == 0,
                  chmod(path, SocketLocation.socketMode) == 0, listen(fd, 4) == 0 else {
                let code = errno
                close(fd)
                unlink(path)
                throw HookServer.StartError.system(call: "bind", errno: code)
            }
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            source.setEventHandler { [weak self] in self?.acceptAll(fd) }
            source.setCancelHandler { close(fd) }
            listenSource = source
            source.resume()
        }
    }

    public func stop() {
        queue.sync {
            listenSource?.cancel()
            listenSource = nil
            dropClient()
            unlink(socketURL.path)
        }
    }

    /// Sends `method` with `params` (a JSON object) and returns the reply's `result` as JSON.
    public func request(_ method: String, params: [String: any Sendable] = [:]) async throws -> Data {
        let body: Data
        do { body = try JSONSerialization.data(withJSONObject: ["method": method, "params": params]) }
        catch { throw LinkError.badReply }
        return try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                guard client >= 0 else { continuation.resume(throwing: LinkError.notConnected); return }
                let id = nextID
                nextID += 1
                guard var object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
                    continuation.resume(throwing: LinkError.badReply); return
                }
                object["id"] = id
                guard var line = try? JSONSerialization.data(withJSONObject: object) else {
                    continuation.resume(throwing: LinkError.badReply); return
                }
                line.append(0x0A)
                pending[id] = continuation
                guard SocketIO.writeAll(client, line) else {
                    pending[id] = nil
                    continuation.resume(throwing: LinkError.disconnected)
                    dropClient()
                    return
                }
                queue.asyncAfter(deadline: .now() + Self.requestTimeout) { [weak self] in
                    self?.pending.removeValue(forKey: id)?.resume(throwing: LinkError.timedOut)
                }
            }
        }
    }

    // MARK: - Queue only

    private func acceptAll(_ listenFD: Int32) {
        while true {
            let fd = accept(listenFD, nil, nil)
            if fd < 0 { return }
            var on: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            SocketIO.setBlocking(fd)
            var uid = uid_t(), gid = gid_t()
            guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else {
                close(fd)
                continue
            }
            dropClient()   // the newest browser wins
            client = fd
            lines = LineReader()
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            source.setEventHandler { [weak self] in self?.readClient(fd) }
            clientSource = source
            source.resume()
            notify()
        }
    }

    private func readClient(_ fd: Int32) {
        guard fd == client else { return }
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
        if count < 0, errno == EINTR || errno == EAGAIN { return }
        guard count > 0 else { dropClient(); return }
        do {
            for line in try lines.feed(Data(buffer[0..<count])) { handle(line) }
        } catch {
            dropClient()
        }
    }

    private func handle(_ line: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
        if object["type"] as? String == "hello" {
            browser = object["browser"] as? String
            notify()
            return
        }
        guard let id = object["id"] as? Int, let continuation = pending.removeValue(forKey: id) else { return }
        if let message = object["error"] as? String {
            continuation.resume(throwing: LinkError.browser(message))
        } else if let result = object["result"],
                  let data = try? JSONSerialization.data(withJSONObject: result, options: [.fragmentsAllowed]) {
            continuation.resume(returning: data)
        } else {
            continuation.resume(throwing: LinkError.badReply)
        }
    }

    private func dropClient() {
        guard client >= 0 else { return }
        clientSource?.cancel()
        clientSource = nil
        close(client)
        client = -1
        browser = nil
        let waiting = pending
        pending = [:]
        for continuation in waiting.values { continuation.resume(throwing: LinkError.disconnected) }
        notify()
    }

    private func notify() {
        guard let onChange else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { onChange() } }
    }
}
