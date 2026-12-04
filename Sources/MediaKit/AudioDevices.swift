import CoreAudio
import Foundation

/// Headsets and speakers connecting, for the island's "Connected" banner (the AirPods image).
/// CoreAudio's device list says when one arrives, with no Bluetooth permission; the battery comes
/// from the system's own Bluetooth report (`system_profiler SPBluetoothDataType`).
@MainActor
public final class AudioDeviceMonitor {
    /// Called with a Bluetooth audio device's name when it connects.
    public var onConnected: ((String) -> Void)?
    private var known: Set<AudioDeviceID> = []
    private var listener: AudioObjectPropertyListenerBlock?

    public init() {}

    public func start() {
        guard listener == nil else { return }
        known = Set(Self.bluetoothDevices().map(\.id))
        var address = Self.devicesAddress
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.changed() }
        }
        listener = block
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
    }

    public func stop() {
        guard let listener else { return }
        var address = Self.devicesAddress
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        self.listener = nil
    }

    private func changed() {
        let now = Self.bluetoothDevices()
        for device in now where !known.contains(device.id) { onConnected?(device.name) }
        known = Set(now.map(\.id))
    }

    private static var devicesAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)

    /// Output devices that connect over Bluetooth, with their names.
    static func bluetoothDevices() -> [(id: AudioDeviceID, name: String)] {
        var address = devicesAddress
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            var transport: UInt32 = 0
            var transportSize = UInt32(MemoryLayout<UInt32>.size)
            var transportAddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType,
                                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            guard AudioObjectGetPropertyData(id, &transportAddress, 0, nil, &transportSize, &transport) == noErr,
                  transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE else { return nil }
            var name: Unmanaged<CFString>?
            var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            var nameAddress = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                                         mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            guard AudioObjectGetPropertyData(id, &nameAddress, 0, nil, &nameSize, &name) == noErr,
                  let value = name?.takeRetainedValue() as String? else { return nil }
            return (id, value)
        }
    }
}

/// A connected Bluetooth device's battery, from the system's Bluetooth report.
public enum BluetoothBattery {
    /// The battery of the connected device called `name`, percent: the main level, or the lower
    /// of the two earbuds (the case is left out).
    public static func level(named name: String) async -> Int? {
        await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            process.arguments = ["SPBluetoothDataType", "-json"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return parse(data, name: name)
        }.value
    }

    static func parse(_ data: Data, name: String) -> Int? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let controllers = root["SPBluetoothDataType"] as? [[String: Any]] else { return nil }
        for controller in controllers {
            for device in controller["device_connected"] as? [[String: Any]] ?? [] {
                guard let info = device[name] as? [String: Any] else { continue }
                if let main = percent(info["device_batteryLevelMain"]) { return main }
                let buds = [percent(info["device_batteryLevelLeft"]), percent(info["device_batteryLevelRight"])].compactMap { $0 }
                return buds.min()
            }
        }
        return nil
    }

    static func percent(_ value: Any?) -> Int? {
        guard let text = value as? String else { return nil }
        return Int(text.trimmingCharacters(in: CharacterSet(charactersIn: "% ")))
    }

    /// The SF Symbol for a device by its name.
    public static func symbol(for name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("airpods max") { return "airpods.max" }
        if lower.contains("airpods pro") { return "airpods.pro" }
        if lower.contains("airpods") { return "airpods" }
        if lower.contains("beats") { return "beats.headphones" }
        if lower.contains("speaker") || lower.contains("homepod") || lower.contains("ember") { return "hifispeaker.fill" }
        return "headphones"
    }
}
