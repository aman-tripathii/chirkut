import Darwin
import Foundation
import Testing
@testable import BrowserBridge

/// The browser channel: native messaging frames, the app-side socket, and the host manifest.
@Suite("Browser bridge")
struct BrowserBridgeTests {
    @Test("Frames round-trip, split anywhere, and oversized frames are refused")
    func framing() throws {
        let a = Data(#"{"id":1}"#.utf8), b = Data(#"{"id":2,"result":{}}"#.utf8)
        let stream = NativeFraming.encode(a) + NativeFraming.encode(b)
        #expect(stream.prefix(4) == Data([UInt8(a.count), 0, 0, 0]))
        var reader = FrameReader()
        var frames: [Data] = []
        for byte in stream { frames += try reader.feed(Data([byte])) }
        #expect(frames == [a, b])

        var big = FrameReader()
        var length = UInt32(NativeFraming.maxFrame + 1).littleEndian
        #expect(throws: FrameReader.Failure.self) { try big.feed(Data(bytes: &length, count: 4)) }
    }

    @Test("Lines split on newlines and skip empty ones")
    func lines() throws {
        var reader = LineReader()
        #expect(try reader.feed(Data("{\"a\":1}\n\n{\"b\"".utf8)) == [Data(#"{"a":1}"#.utf8)])
        #expect(try reader.feed(Data(":2}\n".utf8)) == [Data(#"{"b":2}"#.utf8)])
    }

    @Test("The host manifest allows only Chirkut's extension and points at the host")
    func manifest() throws {
        let object = try JSONSerialization.jsonObject(with: NativeHostManifest.json(hostPath: "/x/chirkut-browser-host")) as? [String: Any]
        #expect(object?["name"] as? String == "app.chirkut.browser")
        #expect(object?["type"] as? String == "stdio")
        #expect(object?["path"] as? String == "/x/chirkut-browser-host")
        #expect(object?["allowed_origins"] as? [String] == ["chrome-extension://\(NativeHostManifest.extensionID)/"])
        #expect(NativeHostManifest.extensionID.count == 32)
        #expect(NativeHostManifest.extensionID.allSatisfy { ("a"..."p").contains($0) })
    }

    /// A socket path short enough for sockaddr_un.
    private func tempSocket() -> URL {
        URL(fileURLWithPath: "/tmp/chk-\(UUID().uuidString.prefix(8))/b.sock")
    }

    private func connect(_ url: URL) throws -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(url.path.utf8)) }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        let ok = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard ok == 0 else { throw POSIXError(.ECONNREFUSED) }
        return fd
    }

    private func readLine(_ fd: Int32) -> [String: Any]? {
        var data = Data()
        var byte: UInt8 = 0
        while read(fd, &byte, 1) == 1 {
            if byte == 0x0A { break }
            data.append(byte)
        }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private func write(_ fd: Int32, _ text: String) {
        let data = Array((text + "\n").utf8)
        _ = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<100 where !condition() { try? await Task.sleep(for: .milliseconds(20)) }
    }

    @Test("A request reaches the browser and its answer comes back; the socket is private")
    func roundTrip() async throws {
        let url = tempSocket()
        let link = BrowserLink(socketURL: url)
        try link.start()
        defer { link.stop(); try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        var info = stat()
        #expect(lstat(url.path, &info) == 0 && info.st_mode & 0o777 == 0o600)

        await #expect(throws: BrowserLink.LinkError.notConnected) { _ = try await link.request("tabs") }

        let fd = try connect(url)
        defer { close(fd) }
        write(fd, #"{"type":"hello","browser":"Brave"}"#)
        await waitUntil { link.connectedBrowser == "Brave" }
        #expect(link.connectedBrowser == "Brave")

        // The fake browser answers whatever it is asked.
        let browser = Task.detached { [self] in
            guard let request = readLine(fd), let id = request["id"] as? Int else { return "" }
            write(fd, #"{"id":\#(id),"result":{"echo":"\#(request["method"] as? String ?? "")"}}"#)
            return request["method"] as? String ?? ""
        }
        let reply = try await link.request("snapshot", params: ["tabId": 7])
        #expect(await browser.value == "snapshot")
        let object = try JSONSerialization.jsonObject(with: reply) as? [String: String]
        #expect(object == ["echo": "snapshot"])
    }

    @Test("A browser error comes back as an error, and a disconnect fails what is pending")
    func errorsAndDisconnect() async throws {
        let url = tempSocket()
        let link = BrowserLink(socketURL: url)
        try link.start()
        defer { link.stop(); try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let fd = try connect(url)
        write(fd, #"{"type":"hello","browser":"Chrome"}"#)
        await waitUntil { link.connectedBrowser != nil }

        let answer = Task.detached { [self] in
            guard let request = readLine(fd), let id = request["id"] as? Int else { return }
            write(fd, #"{"id":\#(id),"error":"No tab is open."}"#)
        }
        await #expect(throws: BrowserLink.LinkError.browser("No tab is open.")) { _ = try await link.request("read") }
        await answer.value

        let leave = Task.detached { [self] in
            _ = readLine(fd)
            close(fd)
        }
        await #expect(throws: BrowserLink.LinkError.disconnected) { _ = try await link.request("tabs") }
        await leave.value
        await waitUntil { link.connectedBrowser == nil }
        #expect(link.connectedBrowser == nil)
    }
}
