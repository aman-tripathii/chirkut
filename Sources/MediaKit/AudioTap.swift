import CoreAudio
import Foundation

/// Listens to the sound one app is playing, through a private Core Audio process tap, and reports
/// bar heights. The app keeps playing as normal. Audio is never saved or sent: each buffer goes
/// through `BeatAnalyzer` and is gone.
///
/// macOS asks for "System Audio Recording" the first time. Without it the tap delivers silence.
@MainActor
public final class AudioTap {
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var procedure: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "app.chirkut.beat", qos: .userInteractive)

    public init() {}

    public var isRunning: Bool { procedure != nil }

    /// Starts listening to `bundleID` and its helper processes. False when the app has no sound
    /// playing or macOS refuses.
    public func start(bundleID: String, onLevels: @escaping @Sendable ([Float]) -> Void) -> Bool {
        stop()
        let processes = Self.audioProcesses().filter { Self.belongs($0.bundleID, to: bundleID) }.map(\.id)
        guard !processes.isEmpty else { return false }
        let description = CATapDescription(stereoMixdownOfProcesses: processes)
        description.name = "Chirkut level meter"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        guard AudioHardwareCreateProcessTap(description, &tap) == noErr else { stop(); return false }

        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var address = Self.address(kAudioTapPropertyFormat)
        guard AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format) == noErr, format.mSampleRate > 0,
              format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32 else { stop(); return false }

        // A private device holding only the tap: the user's own output device is not touched.
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Chirkut level meter",
            kAudioAggregateDeviceUIDKey: "app.chirkut.beat.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString]],
        ]
        guard AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &device) == noErr else { stop(); return false }
        let block = Self.block(BeatAnalyzer(sampleRate: format.mSampleRate), onLevels)
        guard AudioDeviceCreateIOProcIDWithBlock(&procedure, device, queue, block) == noErr,
              AudioDeviceStart(device, procedure) == noErr else { stop(); return false }
        return true
    }

    public func stop() {
        if let procedure {
            AudioDeviceStop(device, procedure)
            AudioDeviceDestroyIOProcID(device, procedure)
        }
        procedure = nil
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
        device = AudioObjectID(kAudioObjectUnknown)
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        tap = AudioObjectID(kAudioObjectUnknown)
    }

    /// Runs on the audio queue. Built outside the main actor, or Swift's isolation check traps there.
    nonisolated private static func block(_ analyzer: BeatAnalyzer,
                                          _ onLevels: @escaping @Sendable ([Float]) -> Void) -> AudioDeviceIOBlock {
        { @Sendable _, input, _, _, _ in
            let buffer = input.pointee.mBuffers
            guard input.pointee.mNumberBuffers > 0, let data = buffer.mData, buffer.mNumberChannels > 0 else { return }
            let channels = Int(buffer.mNumberChannels)
            let frames = Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * channels)
            if let levels = analyzer.feed(data.assumingMemoryBound(to: Float.self), count: frames, stride: channels) {
                onLevels(levels)
            }
        }
    }

    /// Browsers and Electron apps play sound from helper processes ("com.google.Chrome.helper");
    /// Safari from WebKit's.
    nonisolated static func belongs(_ process: String, to app: String) -> Bool {
        process == app || process.hasPrefix(app + ".") || (app == "com.apple.Safari" && process == "com.apple.WebKit.GPU")
    }

    /// Every process playing sound now.
    private static func audioProcesses() -> [(id: AudioObjectID, bundleID: String)] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var list = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &list, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &list, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            var running: UInt32 = 0, runningSize = UInt32(MemoryLayout<UInt32>.size)
            var output = address(kAudioProcessPropertyIsRunningOutput)
            guard AudioObjectGetPropertyData(id, &output, 0, nil, &runningSize, &running) == noErr, running != 0 else { return nil }
            var name: Unmanaged<CFString>?
            var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            var bundle = address(kAudioProcessPropertyBundleID)
            guard AudioObjectGetPropertyData(id, &bundle, 0, nil, &nameSize, &name) == noErr,
                  let name = name?.takeRetainedValue() as String? else { return nil }
            return (id, name)
        }
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }
}
