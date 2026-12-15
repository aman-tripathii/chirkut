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
