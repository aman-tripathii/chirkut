import Testing
@testable import Assistant

/// macOS 27's MediaRemoteUIService keeps the microphone open by itself; Chirkut took it for a call
/// and ignored its talk key (2026-12-11).
@Suite("Who counts as another app recording")
struct OtherRecordersTests {
    let apps = ["us.zoom.xos", "com.google.Chrome", "com.apple.FaceTime"]

    @Test("A Dock app or its helper counts; a background system service does not")
    func counts() {
        #expect(OtherRecorders.counts("us.zoom.xos", isRegular: true, regularApps: apps))
        #expect(OtherRecorders.counts("com.google.Chrome.helper", isRegular: false, regularApps: apps))
        #expect(!OtherRecorders.counts("com.apple.MediaRemoteUIService", isRegular: false, regularApps: apps))
        #expect(!OtherRecorders.counts("com.apple.FaceTimeX", isRegular: false, regularApps: apps))
        #expect(!OtherRecorders.counts(nil, isRegular: false, regularApps: apps))
    }
}
