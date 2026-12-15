import CoreGraphics
import Foundation
import Testing
@testable import Assistant

@Suite("Chirkut's eyes")
struct ScreenFeedTests {
    @Test("Vision's box (normalised, bottom-left) lands in the window's global top-left points")
    func place() {
        let window = CGRect(x: -81, y: 134, width: 640, height: 452)   // a window partly off the left edge, as measured
        let line = ScreenText.place(CGRect(x: 0.05, y: 0.75, width: 0.1, height: 0.025), in: window)
        #expect(abs(line.minX - (-49)) < 0.001 && abs(line.width - 64) < 0.001)
        // The box's top (y + height = 0.775 from the bottom) is 22.5% down from the window's top.
        #expect(abs(line.minY - (134 + 0.225 * 452)) < 0.001 && abs(line.height - 11.3) < 0.001)
    }

    @Test("A call that hangs is abandoned at the deadline; a quick one returns its value")
    func deadline() async throws {
        let quick = try await ScreenFeed.withDeadline(.seconds(2)) { 42 }
        #expect(quick == 42)
        let began = Date()
        await #expect(throws: ToolFailure.self) {
            _ = try await ScreenFeed.withDeadline(.milliseconds(100)) { () async throws -> Int in
                // Ignores cancellation, like the ScreenCaptureKit call that hung.
                await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                    DispatchQueue.global().asyncAfter(deadline: .now() + 3) { done.resume() }
                }
                return 1
            }
        }
        #expect(Date().timeIntervalSince(began) < 1)
    }
}

@Suite("Has the screen settled")
struct SettleDetectorTests {
    @Test("Settled after the quiet time with no real change; small changes are noise")
    func settles() {
        var detector = SettleDetector(quiet: 0.3, noise: 3)
        #expect(detector.isSettled(at: 0))
        detector.feed(at: 1.0, changedCells: 40)
        #expect(!detector.isSettled(at: 1.2) && detector.isSettled(at: 1.3))
        detector.feed(at: 1.4, changedCells: 3)   // a caret's worth: noise
        #expect(detector.isSettled(at: 1.4))
        detector.feed(at: 1.5, changedCells: 4)   // a checkbox's worth: a change
        #expect(!detector.isSettled(at: 1.6))
    }

    @Test("Changed cells are counted once, inside the watched area only, without Chirkut's windows or slivers")
    func change() {
        let area = CGRect(x: 0, y: 0, width: 80, height: 80)   // 10 x 10 cells
        #expect(SettleDetector.change(of: [CGRect(x: 0, y: 0, width: 16, height: 16), CGRect(x: 8, y: 8, width: 16, height: 16)], in: area).cells == 7)
        #expect(SettleDetector.change(of: [CGRect(x: 200, y: 200, width: 50, height: 50)], in: area).cells == 0)
        // A blinking caret, 5x16 pt across grid lines, is not a change.
        #expect(SettleDetector.change(of: [CGRect(x: 6, y: 4, width: 5, height: 16)], in: area).cells == 0)
        // Under Chirkut's own window, edges included: nothing counts, and its cells leave the total.
        let own = CGRect(x: 0, y: 0, width: 20, height: 20)   // touches 3 x 3 cells
        let result = SettleDetector.change(of: [CGRect(x: 0, y: 0, width: 24, height: 24)], in: area, ignoring: [own])
        #expect(result.cells == 0 && abs(result.share) < 1e-9)
        let full = SettleDetector.change(of: [area], in: area, ignoring: [own])
        #expect(full.cells == 91 && abs(full.share - 1) < 1e-9)
    }
}

@Suite("Screen Recording, and noticing when macOS takes it back")
struct ScreenAccessTests {
    @Test("Never allowed is off; allowed before and off now is lost; a recent refusal with the switch on is refused")
    func states() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(ScreenAccess.state(granted: false, wasAllowed: false, refusedAt: nil, now: now) == .off)
        #expect(ScreenAccess.state(granted: false, wasAllowed: true, refusedAt: nil, now: now) == .lost)
        #expect(ScreenAccess.state(granted: true, wasAllowed: true, refusedAt: nil, now: now) == .allowed)
        #expect(ScreenAccess.state(granted: true, wasAllowed: true, refusedAt: now.addingTimeInterval(-60), now: now) == .refused)
        // An old refusal no longer counts.
        #expect(ScreenAccess.state(granted: true, wasAllowed: true, refusedAt: now.addingTimeInterval(-7200), now: now) == .allowed)
        #expect(ScreenAccess.problem(.allowed) == nil && ScreenAccess.problem(.lost)?.contains("allowed before") == true)
    }

    @Test("Only ScreenCaptureKit's user-declined error is a refusal")
    func refusal() {
        #expect(ScreenAccess.isRefusal(NSError(domain: "com.apple.ScreenCaptureKit.SCStreamErrorDomain", code: -3801)))
        #expect(!ScreenAccess.isRefusal(NSError(domain: "com.apple.ScreenCaptureKit.SCStreamErrorDomain", code: -3802)))
        #expect(!ScreenAccess.isRefusal(ToolFailure("That window is not on screen.")))
    }
}
