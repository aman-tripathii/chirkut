import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit
import VideoToolbox

/// Has the screen stopped changing? Fed, per frame, how much of it changed; settled once nothing has changed
/// for `quiet` seconds. Pure, so it is tested without a screen.
public struct SettleDetector: Sendable {
    /// Seconds without change before the screen counts as settled.
    public var quiet: TimeInterval
    /// A frame changing this many 8-point cells or fewer is not a change: a blinking caret (5x18 pt, 3 cells)
    /// kept a still window from ever settling (2026-12-15). A 16-point checkbox covers 4 or more.
    public var noise: Int
    public private(set) var lastChange: TimeInterval?
    public private(set) var lastFrame: TimeInterval?

    public init(quiet: TimeInterval = 0.3, noise: Int = 3) { self.quiet = quiet; self.noise = noise }

    /// One frame: when it came, and how many cells changed (0 for an idle frame).
    public mutating func feed(at time: TimeInterval, changedCells: Int) {
        lastFrame = time
        if changedCells > noise { lastChange = time }
    }

    public func isSettled(at time: TimeInterval) -> Bool {
        guard let lastChange else { return true }
        return time - lastChange >= quiet
    }

    public static let cell: CGFloat = 8
    /// Changed rectangles this thin or thinner (a caret, an underline) are ignored.
    public static let sliver: CGFloat = 6

    /// How much of `area` the dirty rectangles cover, in 8-point cells counted once, leaving out what lies
    /// under `ignoring`: cells changed, and the share of the area's cells. Chirkut's own windows are left out of
    /// the picture, but their animation still shows up as dirty rectangles (the character changed 90 of 100
    /// still frames, 2026-12-15), so the cells they touch are dropped, edges included.
    public static func change(of dirty: [CGRect], in area: CGRect, ignoring: [CGRect] = []) -> (cells: Int, share: Double) {
        guard area.width > 0, area.height > 0, !dirty.isEmpty else { return (0, 0) }
        let cell = Self.cell
        let columns = Int((area.width / cell).rounded(.up)), rows = Int((area.height / cell).rounded(.up))
        func cells(_ rect: CGRect) -> [Int] {
            let clipped = rect.intersection(area)
            guard !clipped.isNull, !clipped.isEmpty else { return [] }
            let x0 = Int(((clipped.minX - area.minX) / cell).rounded(.down)), x1 = min(columns, Int(((clipped.maxX - area.minX) / cell).rounded(.up)))
            let y0 = Int(((clipped.minY - area.minY) / cell).rounded(.down)), y1 = min(rows, Int(((clipped.maxY - area.minY) / cell).rounded(.up)))
            return (y0..<max(y0, y1)).flatMap { row in (x0..<max(x0, x1)).map { row * columns + $0 } }
        }
        let ignored = Set(ignoring.flatMap(cells))
        // A blinking caret is a sliver (5x16 pt) that can touch six cells across grid lines: slivers are not changes.
        let covered = Set(dirty.filter { min($0.width, $0.height) > sliver }.flatMap(cells)).subtracting(ignored)
        let total = columns * rows - ignored.count
        return (covered.count, total > 0 ? Double(covered.count) / Double(total) : 0)
    }
}

/// A live picture of one display with Chirkut's own windows left out. macOS sends no frame while nothing
/// changes (the stream reports those as idle), and names the rectangles that changed in the frames it sends,
/// so watching costs little until something moves. The latest frame is kept for whoever needs to look.
public final class ScreenStream: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    public struct Counts: Sendable { public var complete = 0, idle = 0, other = 0 }

    private struct State {
        var detector = SettleDetector()
        var latest: CVPixelBuffer?
        var counts = Counts()
        var firstFrame: TimeInterval?
        var stopped: Error?
        /// The last 300 complete frames: share changed, the dirty rectangles, and the frame's pixel size.
        var recent: [(share: Double, dirty: [CGRect], size: CGSize)] = []
        /// Where to watch, in display points from the display's top-left; nil for the whole display.
        var focus: CGRect?
        /// Chirkut's own windows, in the same space, refreshed about once a second.
        var own: [CGRect] = []
        var ownRead: TimeInterval = 0
    }

    /// Written on the stream's queue, read from anywhere: one lock around all of it.
    private let lock = NSLock()
    private var _state = State()
    private func withState<T>(_ body: (inout State) -> T) -> T { lock.lock(); defer { lock.unlock() }; return body(&_state) }
    private let queue = DispatchQueue(label: "app.chirkut.screen-stream", qos: .userInitiated)
    private var stream: SCStream?
    public private(set) var displayFrame: CGRect = .zero
    public let framesPerSecond: Int

    public init(framesPerSecond: Int = 10, quiet: TimeInterval = 0.3) {
        self.framesPerSecond = framesPerSecond
        super.init()
        withState { $0.detector.quiet = quiet }
    }

    /// Starts watching the display under the pointer (or the main one), without this app's windows.
    public func start() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let pointer = CGEvent(source: nil)?.location ?? .zero
        guard let display = content.displays.first(where: { $0.frame.contains(pointer) }) ?? content.displays.first else {
            throw ToolFailure("No display to watch.")
        }
        let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
        let configuration = SCStreamConfiguration()
        // Points, not Retina pixels: enough to see what changed and to read most text, at a quarter of the work.
        configuration.width = display.width
        configuration.height = display.height
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(framesPerSecond))
        configuration.queueDepth = 3
        configuration.showsCursor = false
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        displayFrame = display.frame
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        self.stream = stream
    }

    public func stop() async {
        try? await stream?.stopCapture()
        stream = nil
    }

    public var counts: Counts { withState { $0.counts } }

    /// Watch only this rectangle (global top-left points, like a window's frame); nil for the whole display.
    /// Changes elsewhere (a clock, a video in another window) then do not keep the screen from settling.
    public func watch(_ frame: CGRect?) {
        let local = frame.map { $0.offsetBy(dx: -displayFrame.minX, dy: -displayFrame.minY) }
        withState { $0.focus = local; $0.detector = SettleDetector(quiet: $0.detector.quiet, noise: $0.detector.noise) }
    }

    /// This app's on-screen windows, in points from the display's top-left.
    static func ownWindows(in display: CGRect) -> [CGRect] {
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [])
            .filter { ($0[kCGWindowOwnerPID as String] as? pid_t) == ProcessInfo.processInfo.processIdentifier }
            .compactMap { ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) } }
            .map { $0.offsetBy(dx: -display.minX, dy: -display.minY) }
    }
    /// For measuring: what the last complete frames reported as changed.
    public var recentFrames: [(share: Double, dirty: [CGRect], size: CGSize)] { withState { $0.recent } }
    public var firstFrame: TimeInterval? { withState { $0.firstFrame } }
    public var stoppedError: Error? { withState { $0.stopped } }

    public func isSettled(at time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        withState { $0.detector.isSettled(at: time) }
    }

    /// Waits until nothing has changed for the quiet time, or the timeout. True when it settled.
    public func waitUntilSettled(timeout: TimeInterval) async -> Bool {
        let end = ProcessInfo.processInfo.systemUptime + timeout
        while ProcessInfo.processInfo.systemUptime < end {
            if isSettled() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return isSettled()
    }

    /// The newest frame as an image, at display points.
    public func latestImage() -> CGImage? {
        guard let buffer = withState({ $0.latest }) else { return nil }
        var image: CGImage?
        VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &image)
        return image
    }

    // MARK: SCStreamOutput

    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let info = attachments.first, let raw = info[.status] as? Int, let status = SCFrameStatus(rawValue: raw) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        withState { state in
            switch status {
            case .complete:
                state.counts.complete += 1
                state.firstFrame = state.firstFrame ?? now
                let buffer = CMSampleBufferGetImageBuffer(sampleBuffer)
                let size = buffer.map { CGSize(width: CVPixelBufferGetWidth($0), height: CVPixelBufferGetHeight($0)) } ?? .zero
                let dirty = (info[.dirtyRects] as? [NSDictionary] ?? []).compactMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) }
                // The frame is made at display points, so its pixels are points from the display's corner.
                if now - state.ownRead > 1 { state.own = Self.ownWindows(in: displayFrame); state.ownRead = now }
                let change = SettleDetector.change(of: dirty, in: state.focus ?? CGRect(origin: .zero, size: size), ignoring: state.own)
                state.detector.feed(at: now, changedCells: change.cells)
                state.recent.append((change.share, dirty, size))
                if state.recent.count > 300 { state.recent.removeFirst() }
                if let buffer { state.latest = buffer }
            case .idle:
                state.counts.idle += 1
                state.detector.feed(at: now, changedCells: 0)
            default:
                state.counts.other += 1
            }
        }
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        withState { $0.stopped = error }
    }
}
