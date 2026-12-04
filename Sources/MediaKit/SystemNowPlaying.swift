import AppKit
import Foundation

/// macOS's system Now Playing record, the one Control Center shows: any app or browser tab that
/// reports playback (Chrome, Brave, Safari, VLC, podcasts...). Since macOS 15.4 only entitled
/// processes may read it, so Chirkut reads it through the bundled MediaRemote adapter
/// (ThirdParty/mediaremote-adapter, BSD-3-Clause), which runs inside Apple's `/usr/bin/perl`.
///
/// Nothing leaves the Mac: the adapter prints JSON to a pipe and Chirkut reads it.
public enum SystemNowPlaying {
    /// MediaRemote command ids the adapter's `send` takes (kMRTogglePlayPause and friends).
    public enum Command: Int, Sendable {
        case togglePlayPause = 2
        case next = 4
        case previous = 5
    }

    /// Parses one now playing dictionary (the adapter's `get` output, or a non-diff `stream`
    /// payload). Nil when nothing plays. The position is advanced from the record's timestamp to
    /// `now`, so a snapshot read a while ago still reports where the track is.
    public static func parse(_ record: [String: Any], now: Date = Date(),
                             appName: (String) -> String = SystemNowPlaying.appName) -> NowPlaying? {
        guard let rawBundle = record["parentApplicationBundleIdentifier"] as? String ?? record["bundleIdentifier"] as? String,
              !rawBundle.isEmpty,
              let title = (record["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty
        else { return nil }
        let playing = record["playing"] as? Bool ?? false
        let duration = (record["duration"] as? NSNumber)?.doubleValue
        var position = (record["elapsedTime"] as? NSNumber)?.doubleValue
        if playing, let elapsed = position, let stamp = (record["timestamp"] as? String).flatMap(Self.date) {
            let rate = (record["playbackRate"] as? NSNumber)?.doubleValue ?? 1
            position = elapsed + max(0, now.timeIntervalSince(stamp)) * rate
        }
        if let p = position, let d = duration, d > 0 { position = min(max(p, 0), d) }
        let shuffle: Bool? = (record["shuffleMode"] as? NSNumber).map { $0.intValue > 1 }
        return NowPlaying(
            bundleID: rawBundle, appName: appName(rawBundle), title: title,
            artist: (record["artist"] as? String) ?? "", album: (record["album"] as? String) ?? "",
            isPlaying: playing, position: position, duration: duration.flatMap { $0 > 0 ? $0 : nil }, shuffle: shuffle
        )
    }

    /// Parses one line of `stream --no-diff` output: `{"type":"data","diff":false,"payload":{...}}`.
    /// Returns the payload (empty when nothing plays), or nil for a line that is not a full snapshot.
    public static func streamPayload(_ line: Data) -> [String: Any]? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["type"] as? String == "data", object["diff"] as? Bool == false else { return nil }
        return object["payload"] as? [String: Any] ?? [:]
    }

    /// The installed app's name for a bundle id, or the id when it is not installed.
    public static func appName(_ bundleID: String) -> String {
        if let player = MediaPlayer.allCases.first(where: { $0.bundleID == bundleID }) { return player.displayName }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    nonisolated(unsafe) private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) private static let isoPlain = ISO8601DateFormatter()

    static func date(_ text: String) -> Date? { iso.date(from: text) ?? isoPlain.date(from: text) }
}

/// Keeps the adapter's `stream` running and holds the latest snapshot. Restarts it if it exits,
/// a few times; after that `isAvailable` turns false and Chirkut falls back to AppleScript only.
@MainActor
public final class SystemMediaStream {
    public struct Paths: Sendable {
        public let script: URL
        public let framework: URL
        public init(script: URL, framework: URL) {
            self.script = script
            self.framework = framework
        }
    }

    nonisolated private static let perl = URL(fileURLWithPath: "/usr/bin/perl")

    private let paths: Paths
    private var process: Process?
    private var payload: [String: Any] = [:]
    private var restarts = 0
    private var stopped = false

    /// True once the adapter has delivered a snapshot, until it fails for good.
    public private(set) var isAvailable = false
    /// Called on the main actor when the snapshot changes.
    public var onChange: (() -> Void)?

    public init(paths: Paths) { self.paths = paths }

    /// The adapter bundled in the app (Contents/Resources/MediaRemote), or nil in a bare debug build.
    public static func bundled(_ bundle: Bundle = .main) -> SystemMediaStream? {
        guard var resources = bundle.resourceURL?.appendingPathComponent("MediaRemote") else { return nil }
        // In a downloaded copy the framework carries macOS's quarantine flag, and Apple's perl
        // refuses to load it. Use a copy without the flag in Application Support instead.
        if isQuarantined(resources.appendingPathComponent("MediaRemoteAdapter.framework/Versions/A/MediaRemoteAdapter")),
           let clean = cleanCopy(of: resources, version: bundle.infoDictionary?["CFBundleVersion"] as? String ?? "0") {
            resources = clean
        }
        let paths = Paths(script: resources.appendingPathComponent("mediaremote-adapter.pl"),
                          framework: resources.appendingPathComponent("MediaRemoteAdapter.framework"))
        let files = FileManager.default
        guard files.fileExists(atPath: paths.script.path), files.fileExists(atPath: paths.framework.path),
              files.isExecutableFile(atPath: perl.path) else { return nil }
        return SystemMediaStream(paths: paths)
    }

    static func isQuarantined(_ url: URL) -> Bool {
        getxattr(url.path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW) >= 0
    }

    /// `~/Library/Application Support/Chirkut/MediaRemote-<build>`, copied once per build, every
    /// file's quarantine flag removed. Nil if the copy fails (then the bundled one is tried).
    static func cleanCopy(of source: URL, version: String) -> URL? {
        let files = FileManager.default
        let support = files.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Chirkut")
        let target = support.appendingPathComponent("MediaRemote-\(version)")
        let marker = target.appendingPathComponent(".clean")
        if files.fileExists(atPath: marker.path) { return target }
        do {
            try? files.removeItem(at: target)
            try files.createDirectory(at: support, withIntermediateDirectories: true)
            try files.copyItem(at: source, to: target)
            for case let url as URL in files.enumerator(at: target, includingPropertiesForKeys: nil) ?? FileManager.DirectoryEnumerator() {
                removexattr(url.path, "com.apple.quarantine", XATTR_NOFOLLOW)
            }
            removexattr(target.path, "com.apple.quarantine", XATTR_NOFOLLOW)
            try Data().write(to: marker)
            return target
        } catch {
            return nil
        }
    }

    /// The current track, its position advanced to now.
    public func current(now: Date = Date()) -> NowPlaying? {
        SystemNowPlaying.parse(payload, now: now)
    }

    public func start() {
        stopped = false
        guard process == nil else { return }
        Self.stopOrphans(script: paths.script.path)
        let process = Process()
        process.executableURL = Self.perl
        process.arguments = [paths.script.path, paths.framework.path, "stream", "--no-diff", "--no-artwork", "--debounce=150"]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        let lines = LineSplitter()
        out.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { handle.readabilityHandler = nil; return }
            for line in lines.feed(chunk) {
                guard let payload = SystemNowPlaying.streamPayload(line) else { continue }
                let box = PayloadBox(payload)
                Task { @MainActor [weak self] in self?.receive(box.value) }
            }
        }
        process.terminationHandler = { [weak self] _ in
            Task { @MainActor [weak self] in self?.exited() }
        }
        do {
            try process.run()
            self.process = process
        } catch {
            isAvailable = false
        }
    }

    public func stop() {
        stopped = true
        process?.terminate()
        process = nil
    }

    private func receive(_ payload: [String: Any]) {
        restarts = 0
        isAvailable = true
        self.payload = payload
        onChange?()
    }

    private func exited() {
        process = nil
        guard !stopped else { return }
        restarts += 1
        guard restarts <= 3 else {
            isAvailable = false
            payload = [:]
            onChange?()
            return
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2 * (self?.restarts ?? 1)))
            self?.start()
        }
    }

    /// Sends a playback command to the Now Playing app.
    public func send(_ command: SystemNowPlaying.Command) {
        let process = Process()
        process.executableURL = Self.perl
        process.arguments = [paths.script.path, paths.framework.path, "send", String(command.rawValue)]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }

    /// The Now Playing app's artwork, when it reports one (browsers usually do: the video thumbnail).
    public func artwork() async -> Data? {
        let paths = self.paths
        return await Task.detached {
            let process = Process()
            process.executableURL = Self.perl
            process.arguments = [paths.script.path, paths.framework.path, "get"]
            let out = Pipe()
            process.standardOutput = out
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return nil }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard let record = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let base64 = record["artworkData"] as? String,
                  let image = Data(base64Encoded: base64), image.count < 4 << 20, NSImage(data: image) != nil
            else { return nil }
            return image
        }.value
    }
}

extension SystemMediaStream {
    /// Adapters left running by an earlier Chirkut that was killed instead of quit (their parent
    /// is gone, so launchd, pid 1, adopted them). Parses `ps -axo pid=,ppid=,command=`.
    nonisolated static func orphans(in psOutput: String, script: String) -> [Int32] {
        psOutput.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard parts.count == 3, let pid = Int32(parts[0]), parts[1] == "1",
                  parts[2].contains(script), parts[2].contains(" stream") else { return nil }
            return pid
        }
    }

    nonisolated static func stopOrphans(script: String) {
        let ps = Process()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-axo", "pid=,ppid=,command="]
        let out = Pipe()
        ps.standardOutput = out
        ps.standardError = FileHandle.nullDevice
        guard (try? ps.run()) != nil else { return }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        ps.waitUntilExit()
        for pid in orphans(in: String(decoding: data, as: UTF8.self), script: script) { kill(pid, SIGTERM) }
    }
}

/// Splits a byte stream into newline-terminated lines. Used from the pipe's reading thread only.
final class LineSplitter: @unchecked Sendable {
    private var buffer = Data()

    func feed(_ chunk: Data) -> [Data] {
        buffer.append(chunk)
        var lines: [Data] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<newline]
            if !line.isEmpty { lines.append(Data(line)) }
            buffer.removeSubrange(buffer.startIndex...newline)
        }
        return lines
    }
}

/// Carries a JSON dictionary (property-list types only) across to the main actor.
private struct PayloadBox: @unchecked Sendable {
    let value: [String: Any]
    init(_ value: [String: Any]) { self.value = value }
}
