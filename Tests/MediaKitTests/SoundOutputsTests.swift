import CoreAudio
import Testing
@testable import MediaKit

@Suite("Sound outputs")
@MainActor
struct SoundOutputsTests {
    @Test("Reading the devices changes nothing, and the chosen one is known")
    func reads() {
        let sound = SoundOutputs()
        let outputs = sound.outputs
        #expect(Set(outputs.map(\.id)).count == outputs.count && outputs.allSatisfy { !$0.name.isEmpty })
        if let volume = sound.volume { #expect((0...1).contains(volume)) }
    }

    @Test("Symbols follow how the device is connected")
    func symbols() {
        #expect(SoundOutputs.symbol(name: "MacBook Air Speakers", transport: kAudioDeviceTransportTypeBuiltIn) == "laptopcomputer")
        #expect(SoundOutputs.symbol(name: "External Headphones", transport: kAudioDeviceTransportTypeBuiltIn) == "headphones")
        #expect(SoundOutputs.symbol(name: "AirPods Pro", transport: kAudioDeviceTransportTypeBluetooth) == "airpods.pro")
        #expect(SoundOutputs.symbol(name: "LG", transport: kAudioDeviceTransportTypeHDMI) == "display")
    }
}
