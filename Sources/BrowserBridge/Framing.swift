import Foundation

// Chrome's native messaging wire format: each message is UTF-8 JSON preceded by its length as a
// 32-bit unsigned integer in native byte order (little-endian on Apple Silicon). Chrome caps a
// message to the host at 64 MiB and from the host at 1 MiB; Chirkut caps both lower.
// https://developer.chrome.com/docs/extensions/develop/concepts/native-messaging

public enum NativeFraming {
    /// Larger frames are refused (a page snapshot is far smaller).
    public static let maxFrame = 8 << 20
    /// Chrome's limit for one message from the host.
    public static let maxToChrome = 1 << 20

    public static func encode(_ json: Data) -> Data {
        var length = UInt32(json.count).littleEndian
        var frame = Data(bytes: &length, count: 4)
        frame.append(json)
        return frame
    }
}

/// Collects bytes and returns whole frames.
public struct FrameReader {
    private var buffer = Data()
    public init() {}

    public enum Failure: Error, Equatable { case tooLarge(Int) }

    public mutating func feed(_ bytes: Data) throws -> [Data] {
        buffer.append(bytes)
        var frames: [Data] = []
        while buffer.count >= 4 {
            let length = buffer.prefix(4).withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))) }
            guard length <= NativeFraming.maxFrame else { throw Failure.tooLarge(length) }
            guard buffer.count >= 4 + length else { break }
            frames.append(Data(buffer.dropFirst(4).prefix(length)))
            buffer = Data(buffer.dropFirst(4 + length))
        }
        return frames
    }
}

/// Newline-delimited JSON, as used between the host and the app.
public struct LineReader {
    private var buffer = Data()
    public init() {}

    public enum Failure: Error, Equatable { case tooLong }

    public mutating func feed(_ bytes: Data) throws -> [Data] {
        buffer.append(bytes)
        var lines: [Data] = []
        while let index = buffer.firstIndex(of: 0x0A) {
            let line = Data(buffer[buffer.startIndex..<index])
            buffer = Data(buffer[(index + 1)...])
            if !line.isEmpty { lines.append(line) }
        }
        if buffer.count > NativeFraming.maxFrame { throw Failure.tooLong }
        return lines
    }
}

/// Where the app listens for the host.
public enum BrowserSocket {
    public static func url(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library/Application Support/Chirkut/run/browser.sock", isDirectory: false)
    }
}
