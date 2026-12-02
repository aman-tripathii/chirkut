import Foundation
import Testing
@testable import NotchShell

@Suite("Media progress between readings")
struct MediaProgressTests {
    private let read = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("While playing, the position moves on from the last reading, never past the end")
    func moves() {
        let media = IslandMedia(title: "t", subtitle: "s", isPlaying: true, appBundleID: nil,
                                position: 30, duration: 40, capturedAt: read)
        #expect(media.position(at: read.addingTimeInterval(5)) == 35)
        #expect(media.position(at: read.addingTimeInterval(60)) == 40)
    }

    @Test("Paused, it stays put")
    func paused() {
        let media = IslandMedia(title: "t", subtitle: "s", isPlaying: false, appBundleID: nil,
                                position: 30, duration: 40, capturedAt: read)
        #expect(media.position(at: read.addingTimeInterval(5)) == 30)
    }
}
