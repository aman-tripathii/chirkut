import Foundation
import MediaKit
import NotchShell
import Observation

/// Settings › Notch › Music › "Follow the real beat": listens to the playing app while a song plays,
/// and only then. The meters switch to real levels once sound arrives, so without the permission
/// they stay as they were.
@MainActor
@Observable
final class BeatMeter {
    enum Status: Equatable { case off, listening, moving, silent }

    private(set) var status = Status.off
    @ObservationIgnored private let notch: NotchController
    @ObservationIgnored private let tap = AudioTap()
    @ObservationIgnored private var app: String?
    @ObservationIgnored private var track = ""
    @ObservationIgnored private var task: Task<Void, Never>?

    init(notch: NotchController) { self.notch = notch }

    /// Call on every media or settings change. `bundleID` is the playing app, nil when paused or
    /// off. A new song starts over if no sound has been arriving: the permission may have been
    /// given since, or a browser may have restarted its sound process.
    func update(bundleID: String?, track: String) {
        if bundleID == app {
            guard bundleID != nil, track != self.track else { return }
            self.track = track
            guard status == .silent || (status == .moving && BeatLevels.shared.age > 3) else { return }
        }
        app = bundleID
        self.track = track
        stop()
        guard let bundleID else { return }
        status = .listening
        task = Task { [weak self] in await self?.listen(to: bundleID) }
    }

    private func stop() {
        task?.cancel()
        task = nil
        tap.stop()
        status = .off
        notch.setBeatActive(false)
        BeatLevels.shared.reset()
    }

    private func listen(to bundleID: String) async {
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let onLevels: @Sendable ([Float]) -> Void = { levels in
            BeatLevels.shared.set(levels)
            continuation.yield()
            continuation.finish() // only the first sound matters here
        }
        // The app may announce the song a moment before its sound starts.
        for _ in 0..<5 {
            if tap.start(bundleID: bundleID, onLevels: onLevels) { break }
            try? await Task.sleep(for: .seconds(1))
            if Task.isCancelled { return }
        }
        // Long enough to read and answer macOS's question.
        let limit = Task {
            try? await Task.sleep(for: .seconds(tap.isRunning ? 30 : 0))
            continuation.finish()
        }
        var heard = false
        for await _ in stream { heard = true }
        limit.cancel()
        guard !Task.isCancelled else { return }
        if heard {
            status = .moving
            notch.setBeatActive(true)
        } else {
            tap.stop()
            status = .silent
        }
    }

    /// Development (CHIRKUT_BEAT_DEMO=1): made-up sound through the real analyzer and bars, to
    /// measure their cost without listening to anything.
    func startDemo() {
        notch.setBeatActive(true)
        status = .moving
        Task.detached(priority: .userInitiated) {
            let analyzer = BeatAnalyzer(sampleRate: 48000)
            var time: Float = 0
            while !Task.isCancelled {
                let chunk = (0..<512).map { _ -> Float in
                    time += 1 / 48000
                    let beat = exp(-8 * time.truncatingRemainder(dividingBy: 0.5))
                    return beat * sin(2 * .pi * 70 * time) * 0.6 + Float.random(in: -0.1...0.1) * beat
                }
                if let levels = chunk.withUnsafeBufferPointer({ analyzer.feed($0.baseAddress!, count: 512) }) {
                    BeatLevels.shared.set(levels)
                }
                try? await Task.sleep(for: .microseconds(10667))
            }
        }
    }
}
