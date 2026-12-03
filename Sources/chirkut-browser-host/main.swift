import BrowserBridge
import Darwin
import Foundation

// Chrome starts this for the Chirkut extension (and only for it: the host manifest's
// allowed_origins) and talks to it over stdin/stdout in native messaging frames. It relays each
// message, unchanged, to the Chirkut app's browser socket as a JSON line, and back. It holds no
// state and reads nothing itself. When the app is not running it says so once and exits; the
// extension retries later.

/// One message to Chrome.
func sendToChrome(_ json: Data) {
    guard json.count <= NativeFraming.maxToChrome else { return }
    let frame = NativeFraming.encode(json)
    frame.withUnsafeBytes { raw in
        var offset = 0
        while offset < raw.count {
            let written = write(STDOUT_FILENO, raw.baseAddress! + offset, raw.count - offset)
            if written <= 0 { if errno == EINTR { continue }; exit(0) }
            offset += written
        }
    }
}

func connectToApp() -> Int32? {
    let path = BrowserSocket.url().path
    var address = sockaddr_un()
    let bytes = Array(path.utf8)
    guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
    address.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    var on: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    let connected = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    guard connected == 0 else { close(fd); return nil }
    return fd
}

signal(SIGPIPE, SIG_IGN)

guard let app = connectToApp() else {
    sendToChrome(Data(#"{"type":"status","error":"Chirkut is not running."}"#.utf8))
    exit(0)
}

// App -> Chrome, on its own thread.
let appToChrome = Thread {
    var reader = LineReader()
    var buffer = [UInt8](repeating: 0, count: 64 * 1024)
    while true {
        let count = buffer.withUnsafeMutableBytes { read(app, $0.baseAddress, $0.count) }
        if count < 0, errno == EINTR { continue }
        guard count > 0, let lines = try? reader.feed(Data(buffer[0..<count])) else { exit(0) }
        for line in lines { sendToChrome(line) }
    }
}
appToChrome.start()

// Chrome -> app, here. Chrome closing stdin means the extension went away.
var frames = FrameReader()
var buffer = [UInt8](repeating: 0, count: 64 * 1024)
while true {
    let count = buffer.withUnsafeMutableBytes { read(STDIN_FILENO, $0.baseAddress, $0.count) }
    if count < 0, errno == EINTR { continue }
    guard count > 0, let messages = try? frames.feed(Data(buffer[0..<count])) else { exit(0) }
    for message in messages {
        var line = message
        // A JSON message never contains a raw newline (JSON escapes them), so one line is one message.
        guard !line.contains(0x0A) else { continue }
        line.append(0x0A)
        line.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let written = write(app, raw.baseAddress! + offset, raw.count - offset)
                if written <= 0 { if errno == EINTR { continue }; exit(0) }
                offset += written
            }
        }
    }
}
