import AVFoundation
import CoreAudio
import Foundation
import Synchronization

/// One engine that hears and speaks, with macOS's echo cancellation, for the length of a conversation.
///
/// Measured on the user's Mac (2026-12-09): a Hinglish reply played through this engine left the
/// recogniser nothing at all, while the user's own voice still came through, and alone came through
/// better than without it. The earlier failure ("failed to run downlink DSP") was a capture-only
/// engine with the voice played elsewhere: the canceller needs to play what it cancels.
///
/// Only during a conversation: voice processing turns other apps' sound down while it runs. Only
/// with the Mac's own microphone and speakers: other pairs fail (-10875) and headphones need none.
@MainActor
public final class DuplexAudio {
    public static let shared = DuplexAudio()

    /// Every 16 kHz mono buffer heard, on the engine's thread.
    nonisolated public var onSound: (@Sendable (AVAudioPCMBuffer) -> Void)? {
        get { listener.value.withLock { $0 } }
        set { listener.value.withLock { $0 = newValue } }
    }
    public private(set) var isRunning = false
    /// Started or stopped (a conversation began or ended, or the engine gave up).
    public var onChange: ((Bool) -> Void)?

    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var pitch: AVAudioUnitTimePitch?
    private let listener = Listener()
    private final class Listener: Sendable { let value = Mutex<(@Sendable (AVAudioPCMBuffer) -> Void)?>(nil) }
    private var changes: NSObjectProtocol?
    private var restarts = 0
    /// What has been scheduled and not yet heard: a pause keeps it, a stop drops it.
    private var pending = 0
    private var isHeld = false
    /// Raised on every stop: what was scheduled before it is not reported as heard.
    private var generation = 0

    /// Plays at this rate; every voice is converted to it, so nothing is reconnected while running.
    nonisolated static let rate = 48000.0
    nonisolated(unsafe) private static let playFormat = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!

    /// Settings: how far other apps' sound goes down during a conversation (medium unless set).
    public static let dimKey = "voice.dimOthers"
    public static var dimsStrongly: Bool { UserDefaults.standard.string(forKey: dimKey) != "min" }
    /// Bluetooth headphones are the output (the microphone cannot hear what plays).
    public static var headphonesOn: Bool { SoundOutput.isHeadphones }

    /// The Mac's own microphone and speakers are the current ones.
    public static var isPossible: Bool { device(input: true) == true && device(input: false) == true }

    public func start() throws {
        guard !isRunning else { return }
        guard Self.isPossible else { throw VoiceError.noMicrophone }
        let engine = AVAudioEngine(), player = AVAudioPlayerNode(), pitch = AVAudioUnitTimePitch()
        engine.attach(player)
        engine.attach(pitch)
        engine.connect(player, to: pitch, format: Self.playFormat)
        engine.connect(pitch, to: engine.mainMixerNode, format: Self.playFormat)
        // While stopped, and after the player is in place: it is what the canceller takes away.
        try engine.inputNode.setVoiceProcessingEnabled(true)
        // Other apps' sound (music, videos) is dimmed, not paused, while the user talks with Chirkut.
        // The user listened to each level on their Mac (2026-12-09) and kept minimum and medium.
        engine.inputNode.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: Self.dimsStrongly ? .mid : .min)
        let heard = engine.inputNode.outputFormat(forBus: 0)
        guard heard.sampleRate > 0, let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: heard.sampleRate, channels: 1, interleaved: false) else { throw VoiceError.noMicrophone }
        // Built off the main actor: the engine calls it on its own thread.
        engine.inputNode.installTap(onBus: 0, bufferSize: 1600, format: mono, block: Self.tap(from: mono, to: listener))
        VoiceMeter.watch(engine.mainMixerNode)
        engine.prepare()
        try engine.start()
        // Silence while there is nothing to say keeps the canceller's view of the speakers steady.
        player.play()
        self.engine = engine
        self.player = player
        self.pitch = pitch
        isRunning = true
        changes = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuild() }
        }
        onChange?(true)
    }

    public func stop() {
        guard isRunning else { return }
        tearDown()
        restarts = 0
        onChange?(false)
    }

    private func tearDown() {
        if let changes { NotificationCenter.default.removeObserver(changes) }
        changes = nil
        player?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine?.mainMixerNode.removeTap(onBus: 0)
        engine?.stop()
        // Off again, so the next engine (and other apps) start clean.
        try? engine?.inputNode.setVoiceProcessingEnabled(false)
        engine = nil; player = nil; pitch = nil
        isRunning = false
        pending = 0
        isHeld = false
        generation += 1
    }

    /// A device came or went. Built again a few times; after that, the old way takes over.
    private func rebuild() {
        tearDown()
        restarts += 1
        guard restarts <= 3, Self.isPossible else { restarts = 0; onChange?(false); return }
        do { try start() } catch { restarts = 0; onChange?(false) }
    }

    /// Each buffer heard, as 16 kHz mono, to whoever listens.
    nonisolated private static func tap(from mono: AVAudioFormat, to listener: Listener) -> AVAudioNodeTapBlock {
        let out = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
        let converter = AVAudioConverter(from: mono, to: out)
        return { buffer, _ in
            guard let converter, let converted = AVAudioPCMBuffer(pcmFormat: out, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * 16000 / mono.sampleRate) + 64) else { return }
            var given = false, error: NSError?
            converter.convert(to: converted, error: &error) { _, status in
                if given { status.pointee = .noDataNow; return nil }
                given = true
                status.pointee = .haveData
                return buffer
            }
            if error == nil, converted.frameLength > 0 { listener.value.withLock { $0 }?(converted) }
        }
    }

    // MARK: Speaking

    /// Plays a sentence; `onEnd` once it has been heard, not when stopped.
    public func play(_ samples: [Float], rate: Double, semitones: Float, onEnd: @escaping @MainActor () -> Void) {
        guard isRunning, let player, let pitch, let buffer = Self.buffer(samples, rate: rate) else { return onEnd() }
        pitch.pitch = semitones * 100
        pitch.bypass = semitones == 0
        pending += 1
        let mine = generation
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { @Sendable _ in
            Task { @MainActor [weak self] in
                guard let self, self.generation == mine else { return }
                self.pending = max(0, self.pending - 1)
                onEnd()
            }
        }
        if !isHeld, !player.isPlaying { player.play() }
    }

    /// A short sound (a chime) through the canceller; not counted as speech.
    public func chime(_ samples: [Float], rate: Double) {
        guard isRunning, let player, let buffer = Self.buffer(samples, rate: rate) else { return }
        player.scheduleBuffer(buffer, completionHandler: nil)
        if !isHeld, !player.isPlaying { player.play() }
    }

    /// Something is being said or waits, held or not.
    public var isSpeaking: Bool { pending > 0 }

    /// Holds the voice where it is (the user may be talking), or lets it go on.
    public func hold(_ held: Bool) {
        guard isRunning, let player, held != isHeld else { return }
        isHeld = held
        if held { player.pause() } else { player.play() }
    }

    /// Drops everything still to be said; the engine keeps listening.
    public func silence() {
        guard isRunning, let player else { return }
        // Stopping calls back every buffer; those are not "heard".
        generation += 1
        player.stop()
        pending = 0
        isHeld = false
        player.play()
    }

    nonisolated static func buffer(_ samples: [Float], rate: Double) -> AVAudioPCMBuffer? {
        guard !samples.isEmpty, let from = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let source = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: AVAudioFrameCount(samples.count)) else { return nil }
        source.frameLength = source.frameCapacity
        samples.withUnsafeBufferPointer { source.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        if rate == Self.rate { return source }
        guard let converter = AVAudioConverter(from: from, to: playFormat),
              let out = AVAudioPCMBuffer(pcmFormat: playFormat, frameCapacity: AVAudioFrameCount(Double(samples.count) * Self.rate / rate) + 256) else { return nil }
        var given = false, error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if given { status.pointee = .endOfStream; return nil }
            given = true
            status.pointee = .haveData
            return source
        }
        return error == nil && out.frameLength > 0 ? out : nil
    }

    /// True when the current input (or output) is the Mac's own; nil when it cannot be told.
    /// Why echo cancelling cannot run now, for the log and Diagnostics; nil when it can. It needs the Mac's own
    /// microphone and speakers: AirPlay plays about two seconds late, Bluetooth and other speakers are outside
    /// what the canceller hears (Chirkut's voice on an AirPlay output was heard as the user, 2026-12-15).
    public nonisolated static var whyNotPossible: String? {
        let input = transport(input: true), output = transport(input: false)
        if output != kAudioDeviceTransportTypeBuiltIn { return "the sound goes to \(name(output)), not the Mac's own speakers" }
        if input != kAudioDeviceTransportTypeBuiltIn { return "the microphone is \(name(input)), not the Mac's own" }
        return nil
    }

    nonisolated static func name(_ transport: UInt32?) -> String {
        switch transport {
        case kAudioDeviceTransportTypeAirPlay: "AirPlay"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: "a Bluetooth device"
        case kAudioDeviceTransportTypeUSB: "a USB device"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: "a display"
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate: "a virtual or combined device"
        case nil: "unknown"
        default: "another device"
        }
    }

    nonisolated static func transport(input: Bool) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return nil }
        address.mSelector = kAudioDevicePropertyTransportType
        var transport: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &transport) == noErr else { return nil }
        return transport
    }

    nonisolated static func device(input: Bool) -> Bool? {
        var address = AudioObjectPropertyAddress(mSelector: input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return nil }
        address.mSelector = kAudioDevicePropertyTransportType
        var transport: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &transport) == noErr else { return nil }
        return transport == kAudioDeviceTransportTypeBuiltIn
    }
}
