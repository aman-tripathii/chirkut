import Testing
@testable import MediaKit

@Suite("Volume and brightness keys")
struct MediaKeysTests {
    /// The first data field of a system-defined event: the key's code, then down (0x0A) or up (0x0B).
    private func data(_ code: Int, down: Bool = true, repeated: Bool = false) -> Int { code << 16 | (down ? 0x0A : 0x0B) << 8 | (repeated ? 1 : 0) }

    @Test("Each key is told apart when it goes down")
    func keys() {
        #expect(MediaKey.pressed(subtype: 8, data1: data(0)) == .volumeUp)
        #expect(MediaKey.pressed(subtype: 8, data1: data(1)) == .volumeDown)
        #expect(MediaKey.pressed(subtype: 8, data1: data(7)) == .mute)
        #expect(MediaKey.pressed(subtype: 8, data1: data(2)) == .brightnessUp)
        #expect(MediaKey.pressed(subtype: 8, data1: data(3)) == .brightnessDown)
    }

    @Test("A held key counts each time it repeats")
    func held() {
        #expect(MediaKey.pressed(subtype: 8, data1: data(1, repeated: true)) == .volumeDown)
    }

    @Test("A key going up, another key and another kind of event are ignored")
    func ignored() {
        #expect(MediaKey.pressed(subtype: 8, data1: data(0, down: false)) == nil)
        #expect(MediaKey.pressed(subtype: 8, data1: data(16)) == nil) // play
        #expect(MediaKey.pressed(subtype: 7, data1: data(0)) == nil)
    }

    @Test("Volume keys and brightness keys are told apart")
    func kinds() {
        #expect(MediaKey.mute.isVolume && MediaKey.volumeUp.isVolume && !MediaKey.brightnessDown.isVolume)
    }

    @Test("Reading the brightness changes nothing and stays between 0 and 1")
    func brightness() {
        if let level = DisplayBrightness.read() { #expect((0...1).contains(level)) }
    }
}
