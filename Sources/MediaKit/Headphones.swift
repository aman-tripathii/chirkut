import CoreBluetooth
import Foundation
import IOBluetooth
import Observation

/// A paired Bluetooth device as the system reports it: headphones and speakers, or a mouse or keyboard with a battery.
public struct BluetoothDevice: Equatable, Sendable, Identifiable {
    /// Its Bluetooth address.
    public let id: String
    public let name: String
    public let connected: Bool
    public let isAudio: Bool
    public let symbol: String
    /// Percent; nil when the device does not say. Earbuds report left, right and case; others one figure.
    public var main: Int?, left: Int?, right: Int?, box: Int?

    /// What is left before the sound stops: the one figure, or the lower earbud. The case does not count.
    public var lowest: Int? { main ?? [left, right].compactMap { $0 }.min() }

    /// Left, right and case with their short names; empty for a device with one battery.
    public var parts: [(label: String, percent: Int)] {
        guard left != nil || right != nil else { return [] }
        return [("L", left), ("R", right), ("Case", box)].compactMap { part in part.1.map { (part.0, $0) } }
    }
}

/// The system's own Bluetooth report (`system_profiler SPBluetoothDataType`): paired devices and their batteries,
/// with no Bluetooth permission. It takes about 0.15 s.
public enum BluetoothReport {
    public static func devices() async -> [BluetoothDevice] {
        await Task.detached {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            process.arguments = ["SPBluetoothDataType", "-json"]
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return [] }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return parse(data)
        }.value
    }

    /// Connected first, then by name. Left out: phones and other things without sound or a battery.
    static func parse(_ data: Data) -> [BluetoothDevice] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let controllers = root["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        var found: [BluetoothDevice] = []
        for controller in controllers {
            for (key, connected) in [("device_connected", true), ("device_not_connected", false)] {
                for entry in controller[key] as? [[String: Any]] ?? [] {
                    for (name, value) in entry {
                        guard let info = value as? [String: Any], let id = info["device_address"] as? String else { continue }
                        let kind = info["device_minorType"] as? String ?? ""
                        func level(_ part: String) -> Int? { connected ? percent(info["device_batteryLevel" + part]) : nil }
                        let device = BluetoothDevice(id: id, name: name, connected: connected, isAudio: isAudio(name: name, kind: kind), symbol: symbol(for: name, kind: kind),
                                                     main: level("Main"), left: level("Left"), right: level("Right"), box: level("Case"))
                        if device.isAudio || device.lowest != nil, !found.contains(where: { $0.id == id }) { found.append(device) }
                    }
                }
            }
        }
        return found.sorted {
            if $0.connected != $1.connected { return $0.connected }
            if $0.isAudio != $1.isAudio { return $0.isAudio }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    static func percent(_ value: Any?) -> Int? {
        guard let text = value as? String, let level = Int(text.trimmingCharacters(in: CharacterSet(charactersIn: "% "))) else { return nil }
        return (0...100).contains(level) ? level : nil
    }

    static func isAudio(name: String, kind: String) -> Bool {
        let kind = kind.lowercased(), name = name.lowercased()
        return ["head", "speaker", "audio", "hands", "earbud"].contains { kind.contains($0) } || name.contains("airpods") || name.contains("beats")
    }

    /// The SF Symbol for a device, by its name and what it says it is.
    public static func symbol(for name: String, kind: String = "") -> String {
        let lower = name.lowercased(), kind = kind.lowercased()
        if lower.contains("airpods max") { return "airpods.max" }
        if lower.contains("airpods pro") { return "airpods.pro" }
        if lower.contains("airpods") { return "airpods" }
        if lower.contains("beats") { return "beats.headphones" }
        if kind.contains("speaker") || lower.contains("speaker") || lower.contains("homepod") || lower.contains("ember") { return "hifispeaker.fill" }
        if kind.contains("keyboard") || lower.contains("keyboard") { return "keyboard" }
        if kind.contains("mouse") || lower.contains("mouse") { return "computermouse.fill" }
        if kind.contains("trackpad") || lower.contains("trackpad") { return "rectangle.and.hand.point.up.left.fill" }
        if kind.contains("gamepad") || lower.contains("controller") { return "gamecontroller.fill" }
        return "headphones"
    }
}

/// The Home tab's headphones: what is paired, its batteries, and connecting with one click.
@MainActor
@Observable
public final class Headphones {
    public enum Outcome: Equatable, Sendable { case connected, notAllowed, failed }

    public private(set) var devices: [BluetoothDevice] = []
    /// The device being connected.
    public private(set) var connecting: String?
    /// Why the last try did not work.
    public private(set) var note: String?
    /// The user has to allow Bluetooth in System Settings first.
    public private(set) var needsPermission = false
    /// The first report has arrived.
    public private(set) var isLoaded = false
    /// Called with the name of a device the user chose, once it is connected: the sound should go there.
    @ObservationIgnored public var onChosen: ((String) -> Void)?

    @ObservationIgnored private let read: () async -> [BluetoothDevice]
    @ObservationIgnored private let open: (String) async -> Outcome

    public convenience init() { self.init(read: BluetoothReport.devices, open: BluetoothLink.connect) }
    init(read: @escaping () async -> [BluetoothDevice], open: @escaping (String) async -> Outcome) { self.read = read; self.open = open }

    public func refresh() async {
        let now = await read()
        isLoaded = true
        if now != devices { devices = now }
    }

    /// Connects a paired device and sends the sound to it; one that is connected already only gets the sound.
    public func choose(_ id: String) async {
        guard connecting == nil, let device = devices.first(where: { $0.id == id }), device.isAudio else { return }
        note = nil
        if device.connected { onChosen?(device.name); return }
        connecting = id
        let outcome = await open(id)
        connecting = nil
        needsPermission = outcome == .notAllowed
        switch outcome {
        case .connected: onChosen?(device.name)
        case .notAllowed: note = "Allow Bluetooth for Chirkut"
        case .failed: note = "\(device.name) did not answer"
        }
        await refresh()
    }
}

/// Connects a paired device. This is the one part that needs the Bluetooth permission, so macOS asks at the
/// first click on Connect and never before. The order (ask first, then connect off the main thread) follows Veylit (MIT).
enum BluetoothLink {
    static func connect(_ id: String) async -> Headphones.Outcome {
        guard await BluetoothPermission.ask() else { return .notAllowed }
        // Waits for the device to answer, several seconds when it is away.
        return await Task.detached {
            guard let device = IOBluetoothDevice(addressString: id) else { return .failed }
            return device.isConnected() || device.openConnection() == kIOReturnSuccess ? .connected : .failed
        }.value
    }
}

/// Asks through CoreBluetooth: IOBluetooth would hold its thread until the question is answered.
@MainActor
private final class BluetoothPermission: NSObject, CBCentralManagerDelegate {
    private static var asking: BluetoothPermission?
    private var central: CBCentralManager?
    private var answer: CheckedContinuation<Void, Never>?

    static func ask() async -> Bool {
        if CBManager.authorization == .notDetermined, asking == nil {
            let one = BluetoothPermission()
            asking = one
            await withCheckedContinuation { done in
                one.answer = done
                one.central = CBCentralManager(delegate: one, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
            }
            asking = nil
        }
        return CBManager.authorization == .allowedAlways
    }

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard CBManager.authorization != .notDetermined else { return }
        MainActor.assumeIsolated { answer?.resume(); answer = nil }
    }
}
