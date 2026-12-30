import AudioToolbox
import CoreAudio
import Foundation

/// Where the Mac's sound goes and how loud: the devices of the Sound menu, the chosen one and its volume.
/// Listens to CoreAudio, so nothing is polled, and needs no permission. The list's rules follow Veylit (MIT).
@MainActor
public final class SoundOutputs {
    public struct Output: Equatable, Sendable, Identifiable {
        public let id: UInt32
        public let name: String
        public let symbol: String
    }

    /// Called when the devices, the chosen one, its volume or its mute change.
    public var onChange: (() -> Void)?
    private var listener: AudioObjectPropertyListenerBlock?
    /// The device whose volume is listened to.
    private var watched: AudioObjectID?

    public init() {}

    public func start() {
        guard listener == nil else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in MainActor.assumeIsolated { self?.changed() } }
        listener = block
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] { listen(Self.system, Self.address(selector), block) }
        changed()
    }

    public func stop() {
        guard let listener else { return }
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] { unlisten(Self.system, Self.address(selector), listener) }
        watch(nil)
        self.listener = nil
    }

    public var outputs: [Output] {
        Self.list(Self.system, Self.address(kAudioHardwarePropertyDevices)).compactMap { id in
            // Microphones have no output stream.
            guard !Self.list(id, Self.address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)).isEmpty,
                  let name = Self.name(id) else { return nil }
            let transport: UInt32 = Self.read(id, Self.address(kAudioDevicePropertyTransportType)) ?? 0
            // Devices apps make for themselves; nobody picks one by hand.
            guard ![kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate].contains(transport), !name.hasPrefix("CADefaultDevice"),
                  (Self.read(id, Self.address(kAudioDevicePropertyIsHidden)) as UInt32?) != 1 else { return nil }
            return Output(id: id, name: name, symbol: Self.symbol(name: name, transport: transport))
        }
    }

    public var current: UInt32? { Self.read(Self.system, Self.address(kAudioHardwarePropertyDefaultOutputDevice)).flatMap { $0 == kAudioObjectUnknown ? nil : $0 } }

    @discardableResult
    public func select(_ id: UInt32) -> Bool { Self.write(id, to: Self.system, Self.address(kAudioHardwarePropertyDefaultOutputDevice)) }

    /// 0...1, zero while muted; nil when the device has no volume of its own (many displays over HDMI).
    public var volume: Double? {
        get {
            guard let id = current, Self.canSet(id, Self.volumeAddress), let level: Float32 = Self.read(id, Self.volumeAddress) else { return nil }
            let muted: UInt32 = Self.read(id, Self.muteAddress) ?? 0
            return muted == 1 ? 0 : Double(level)
        }
        set {
            guard let newValue, let id = current else { return }
            let level = min(max(newValue, 0), 1)
            Self.write(Float32(level), to: id, Self.volumeAddress)
            // Turning it up while muted means hearing it.
            if level > 0, (Self.read(id, Self.muteAddress) as UInt32?) == 1 { Self.write(UInt32(0), to: id, Self.muteAddress) }
        }
    }

    nonisolated static func symbol(name: String, transport: UInt32) -> String {
        let lower = name.lowercased()
        switch transport {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return BluetoothBattery.symbol(for: name)
        case kAudioDeviceTransportTypeAirPlay: return "airplay.audio"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "display"
        case kAudioDeviceTransportTypeBuiltIn: return lower.contains("headphone") ? "headphones" : "laptopcomputer"
        default: return lower.contains("display") ? "display" : lower.contains("head") ? "headphones" : "hifispeaker.fill"
        }
    }

    private func changed() {
        if watched != current { watch(current) }
        onChange?()
    }

    private func watch(_ id: AudioObjectID?) {
        guard let listener else { return }
        if let watched { for address in [Self.volumeAddress, Self.muteAddress] { unlisten(watched, address, listener) } }
        watched = id
        if let id { for address in [Self.volumeAddress, Self.muteAddress] { listen(id, address, listener) } }
    }

    // MARK: CoreAudio

    private static let system = AudioObjectID(kAudioObjectSystemObject)
    /// The volume the Sound menu shows: one figure for all channels.
    private static let volumeAddress = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput)
    private static let muteAddress = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)

    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private func listen(_ id: AudioObjectID, _ address: AudioObjectPropertyAddress, _ block: @escaping AudioObjectPropertyListenerBlock) {
        var address = address
        AudioObjectAddPropertyListenerBlock(id, &address, .main, block)
    }

    private func unlisten(_ id: AudioObjectID, _ address: AudioObjectPropertyAddress, _ block: @escaping AudioObjectPropertyListenerBlock) {
        var address = address
        AudioObjectRemovePropertyListenerBlock(id, &address, .main, block)
    }

    private static func read<Value: BitwiseCopyable & ExpressibleByIntegerLiteral>(_ id: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Value? {
        var address = address, value: Value = 0, size = UInt32(MemoryLayout<Value>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    @discardableResult
    private static func write<Value: BitwiseCopyable>(_ value: Value, to id: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Bool {
        var address = address, value = value
        return AudioObjectSetPropertyData(id, &address, 0, nil, UInt32(MemoryLayout<Value>.size), &value) == noErr
    }

    private static func canSet(_ id: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Bool {
        var address = address, settable: DarwinBoolean = false
        return AudioObjectHasProperty(id, &address) && AudioObjectIsPropertySettable(id, &address, &settable) == noErr && settable.boolValue
    }

    private static func list(_ id: AudioObjectID, _ address: AudioObjectPropertyAddress) -> [AudioObjectID] {
        var address = address, size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func name(_ id: AudioObjectID) -> String? {
        var address = address(kAudioObjectPropertyName), name: Unmanaged<CFString>?, size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }
}
