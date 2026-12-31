import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit
import Synchronization
import Vision

/// Chirkut's eyes: one window's pixels, captured in the app (no file, no helper process), and the text in them
/// with where each line sits on screen. Nothing captured leaves the Mac; only recognised text is returned.
///
/// ScreenCaptureKit's `captureImage` hung for 90 s in a command-line probe (docs/research/mac-assistant-harness-and-control.md),
/// so every capture has a deadline, and `screencapture -l` stays as the fallback.
public enum ScreenFeed {
    public enum Path: String, Sendable { case screenCaptureKit, screencapture }

    public struct Capture: @unchecked Sendable {   // CGImage is immutable
        public let image: CGImage
        /// The window in global top-left points.
        public let frame: CGRect
        public let path: Path
    }

    /// The deadline for one ScreenCaptureKit capture before the fallback is used.
    public static let deadline: Duration = .seconds(3)

    /// The app's frontmost normal window (window list order is front to back), with its frame.
    public static func frontWindow(of pid: pid_t) -> (id: CGWindowID, frame: CGRect)? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        guard let info = list.first(where: { ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 }),
              let id = info[kCGWindowNumber as String] as? CGWindowID else { return nil }
        let bounds = (info[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) } ?? .zero
        return (id, bounds)
    }

    /// Where a window is now (global top-left points), or nil once it is gone.
    public static func frame(of id: CGWindowID) -> CGRect? {
        let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]] ?? []
        return list.first.flatMap { ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) } }
    }

    /// One window, ScreenCaptureKit first. `using` forces one path (the bench compares them).
    public static func capture(window id: CGWindowID, frame: CGRect, using path: Path? = nil) async throws -> Capture {
        if path != .screencapture {
            do {
                let image = try await withDeadline(deadline) { try await screenCaptureKit(id) }
                ScreenAccess.noteCaptured()
                return Capture(image: image, frame: frame, path: .screenCaptureKit)
            } catch {
                // macOS saying no is not a reason to try the helper: it would be refused too.
                if ScreenAccess.isRefusal(error) { ScreenAccess.noteRefused(); throw ToolFailure(ScreenAccess.problem(.refused) ?? "Refused.") }
                if path != nil { throw error }
            }
        }
        return Capture(image: try await screencapture(id), frame: frame, path: .screencapture)
    }

    /// Whether two pictures of a window are the same to the last pixel. False when either cannot be read.
    static func isSame(_ first: CGImage, _ second: CGImage) -> Bool {
        guard first.width == second.width, first.height == second.height, first.bytesPerRow == second.bytesPerRow,
              first.bitsPerPixel == second.bitsPerPixel, let a = first.dataProvider?.data, let b = second.dataProvider?.data else { return false }
        return CFEqual(a, b)
    }

    static func screenCaptureKit(_ id: CGWindowID) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let window = content.windows.first(where: { $0.windowID == id }) else { throw ToolFailure("That window is not on screen.") }
        // The window alone: anything floating over it (Chirkut's island, its character) is not in the picture.
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let configuration = SCStreamConfiguration()
        configuration.width = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale))
        configuration.height = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale))
        configuration.showsCursor = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }

    static func screencapture(_ id: CGWindowID) async throws -> CGImage {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-capture-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-o", "-l", String(id), file.path]
        try process.run()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async { process.waitUntilExit(); done.resume() }
        }
        guard process.terminationStatus == 0, let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw ToolFailure("Could not capture the window.") }
        return image
    }

    /// Runs `work`, or throws when the deadline passes first. Unlike a task group it does not wait for a hung
    /// call to finish: the call is cancelled and left behind.
    public static func withDeadline<T: Sendable>(_ limit: Duration, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let settled = Mutex(false)
        func claim() -> Bool { settled.withLock { done in defer { done = true }; return !done } }
        return try await withCheckedThrowingContinuation { continuation in
            let task = Task {
                do { let value = try await work(); if claim() { continuation.resume(returning: value) } }
                catch { if claim() { continuation.resume(throwing: error) } }
            }
            Task {
                try? await Task.sleep(for: limit)
                if claim() { task.cancel(); continuation.resume(throwing: ToolFailure("The capture did not finish in time.")) }
            }
        }
    }
}

/// On-device text recognition with positions.
public enum ScreenText {
    public struct Line: Sendable, Equatable {
        public let text: String
        /// Global top-left points.
        public let frame: CGRect
    }

    /// `fast` for the agent's loop, `accurate` for reading a page to the user. The accurate model's first call
    /// loads it (25.9 s measured by CLI), so `prewarm` runs it once on a tiny image at launch.
    public static func recognize(_ image: CGImage, in window: CGRect, accurate: Bool) async throws -> [Line] {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = accurate ? .accurate : .fast
                request.usesLanguageCorrection = accurate
                do {
                    try VNImageRequestHandler(cgImage: image).perform([request])
                    let lines = (request.results ?? []).compactMap { observation -> Line? in
                        guard let text = observation.topCandidates(1).first?.string else { return nil }
                        return Line(text: text, frame: place(observation.boundingBox, in: window))
                    }
                    continuation.resume(returning: lines)
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    /// Vision's box (normalised, bottom-left origin) in the window's global top-left points.
    public static func place(_ box: CGRect, in window: CGRect) -> CGRect {
        CGRect(x: window.minX + box.minX * window.width, y: window.minY + (1 - box.maxY) * window.height,
               width: box.width * window.width, height: box.height * window.height)
    }

    @MainActor private static var warming: Task<Void, Never>?

    /// Once per launch, when a conversation starts and Screen Recording is on: the accurate recogniser's first
    /// call took 25.3 s in the app (Eyes bench 2026-12-15) and both together add about 126 MB, so not at launch.
    @MainActor public static func prewarmOnce() {
        guard warming == nil, CGPreflightScreenCaptureAccess() else { return }
        warming = Task.detached(priority: .utility) { await prewarm() }
    }

    /// Loads both recognisers once, on a small blank image, off the main thread.
    public static func prewarm() async {
        guard let context = CGContext(data: nil, width: 64, height: 32, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue), let image = context.makeImage() else { return }
        _ = try? await recognize(image, in: CGRect(x: 0, y: 0, width: 64, height: 32), accurate: true)
        _ = try? await recognize(image, in: CGRect(x: 0, y: 0, width: 64, height: 32), accurate: false)
    }
}
