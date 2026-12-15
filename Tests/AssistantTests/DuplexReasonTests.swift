import CoreAudio
import Testing
@testable import Assistant

@Suite("Why echo cancelling is off")
struct DuplexReasonTests {
    @Test("Each output kind is named plainly")
    func names() {
        #expect(DuplexAudio.name(kAudioDeviceTransportTypeAirPlay) == "AirPlay")
        #expect(DuplexAudio.name(kAudioDeviceTransportTypeBluetooth) == "a Bluetooth device")
        #expect(DuplexAudio.name(kAudioDeviceTransportTypeHDMI) == "a display")
        #expect(DuplexAudio.name(nil) == "unknown")
    }
}
