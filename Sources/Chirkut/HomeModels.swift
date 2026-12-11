import Assistant
import AppKit
import Darwin
import Foundation
import NotchShell
import Observation

/// CPU load, CPU temperature and memory for the Home tab's graphs, sampled every 1.5 s (Mach's
/// host counters; the temperature through `Thermals`). Battery is still read for other uses.
@MainActor
@Observable
final class SystemStats {
    static let samples = 40

    private(set) var cpu: [Double] = []
    private(set) var battery: [Double] = []
    private(set) var batteryPercent: Int?
    /// CPU temperature in °C, newest last.
    private(set) var temperature: [Double] = []
    /// Memory in use (app memory, wired, compressed) as a share of physical memory, 0…1.
    private(set) var memory: [Double] = []
    private(set) var onAdapter = false

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var viewers = 0
    @ObservationIgnored private var previous: (busy: UInt64, total: UInt64)?

    var cpuNow: Double { cpu.last ?? 0 }
    var memoryNow: Double { memory.last ?? 0 }
    var temperatureNow: Double? { temperature.last }
    @ObservationIgnored private lazy var thermals = Thermals()

    /// Samples every 1.5 s while Home is on screen, every 10 s otherwise (so the graphs already
    /// have a history when Home opens, at a fraction of the cost).
    @ObservationIgnored var isVisible = false

    func start() {
        viewers += 1
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.sample()
                let visible = self?.isVisible ?? false
                try? await Task.sleep(for: .milliseconds(visible ? 1500 : 10_000))
            }
        }
    }

    func stop() {
        viewers = max(0, viewers - 1)
        guard viewers == 0 else { return }
        task?.cancel()
        task = nil
    }

    private func sample() {
        if let now = Self.cpuTicks() {
            if let previous {
                cpu.append(Self.load(from: previous, to: now))
                if cpu.count > Self.samples { cpu.removeFirst(cpu.count - Self.samples) }
            }
            previous = now
        }
        if let celsius = thermals.cpuTemperature() {
            temperature.append(celsius)
            if temperature.count > Self.samples { temperature.removeFirst(temperature.count - Self.samples) }
        }
        if let used = Self.memoryUsed() {
            memory.append(used)
            if memory.count > Self.samples { memory.removeFirst(memory.count - Self.samples) }
        }
        let power = PowerMonitor.read()
        onAdapter = power.onAdapter
        batteryPercent = power.percent
        if let percent = power.percent {
            battery.append(Double(percent) / 100)
            if battery.count > Self.samples { battery.removeFirst(battery.count - Self.samples) }
        }
    }

    /// Busy share of CPU time between two readings of the host's tick counters, 0…1.
    nonisolated static func load(from a: (busy: UInt64, total: UInt64), to b: (busy: UInt64, total: UInt64)) -> Double {
        guard b.total > a.total else { return 0 }
        return min(max(Double(b.busy &- a.busy) / Double(b.total - a.total), 0), 1)
    }

    /// Memory in use like Activity Monitor's "Memory Used": app memory (internal pages that are not
    /// purgeable), wired and compressed, over physical memory.
    nonisolated static func memoryUsed() -> Double? {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let pages = UInt64(info.internal_page_count) - min(UInt64(info.purgeable_count), UInt64(info.internal_page_count))
            + UInt64(info.wire_count) + UInt64(info.compressor_page_count)
        let total = Double(ProcessInfo.processInfo.physicalMemory)
        guard total > 0 else { return nil }
        return min(max(Double(pages) * Double(getpagesize()) / total, 0), 1)
    }

    /// The host's CPU ticks: busy (user + system + nice) and total.
    nonisolated static func cpuTicks() -> (busy: UInt64, total: UInt64)? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let user = UInt64(info.cpu_ticks.0), system = UInt64(info.cpu_ticks.1)
        let idle = UInt64(info.cpu_ticks.2), nice = UInt64(info.cpu_ticks.3)
        return (user + system + nice, user + system + nice + idle)
    }
}

/// The Home tab's Focus timer: Focus or Break, minutes picked on the ruler, start, pause, reset.
/// The end is a date, so the timer keeps time while the island is closed.
@MainActor
@Observable
final class FocusTimer {
    enum Mode: String { case focus, rest }

    static let range = 1...90
    private static let minutesKey = "home.focus.minutes"
    private static let soundKey = "home.focus.sound"

    var mode: Mode = .focus
    private(set) var minutes: [Mode: Int] = [.focus: 25, .rest: 5]
    private(set) var endsAt: Date?
    /// Seconds left while paused.
    private(set) var pausedLeft: TimeInterval?
    var soundOn: Bool {
        didSet { UserDefaults.standard.set(soundOn, forKey: Self.soundKey) }
    }
    /// Called when a run reaches zero, with the mode that finished.
    @ObservationIgnored var onFinish: ((Mode) -> Void)?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    /// The minutes when a ruler drag began.
    @ObservationIgnored var dragStart: Int?

    @ObservationIgnored var isQuiet: () -> Bool = { false }

    init() {
        UserDefaults.standard.register(defaults: [Self.soundKey: true])
        soundOn = UserDefaults.standard.bool(forKey: Self.soundKey)
        if let stored = UserDefaults.standard.dictionary(forKey: Self.minutesKey) as? [String: Int] {
            for (key, value) in stored { if let mode = Mode(rawValue: key) { minutes[mode] = value } }
        }
    }

    var isRunning: Bool { endsAt != nil }
    var isPaused: Bool { pausedLeft != nil }
    var selectedMinutes: Int { minutes[mode] ?? 25 }

    func left(at now: Date) -> TimeInterval {
        if let endsAt { return max(0, endsAt.timeIntervalSince(now)) }
        return pausedLeft ?? TimeInterval(selectedMinutes * 60)
    }

    func setMinutes(_ value: Int) {
        guard !isRunning else { return }
        minutes[mode] = min(max(value, Self.range.lowerBound), Self.range.upperBound)
        pausedLeft = nil
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: minutes.map { ($0.key.rawValue, $0.value) }),
                                  forKey: Self.minutesKey)
    }

    func select(_ mode: Mode) {
        guard !isRunning, mode != self.mode else { return }
        self.mode = mode
        pausedLeft = nil
    }

    func startOrPause(now: Date = Date()) {
        if let endsAt {
            pausedLeft = max(0, endsAt.timeIntervalSince(now))
            self.endsAt = nil
            ticker?.cancel()
        } else {
            let left = pausedLeft ?? TimeInterval(selectedMinutes * 60)
            pausedLeft = nil
            endsAt = now.addingTimeInterval(left)
            schedule(left)
        }
    }

    func reset() {
        ticker?.cancel()
        endsAt = nil
        pausedLeft = nil
    }

    private func schedule(_ seconds: TimeInterval) {
        ticker?.cancel()
        ticker = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            let finished = self.mode
            self.endsAt = nil
            self.pausedLeft = nil
            self.mode = finished == .focus ? .rest : .focus
            if self.soundOn, !self.isQuiet() { NSSound(named: NSSound.Name("Glass"))?.play() }
            self.onFinish?(finished)
        }
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.up))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// The Home tab's to-do list, kept on this Mac in UserDefaults.
@MainActor
@Observable
final class TodoStore {
    struct Todo: Codable, Identifiable, Equatable {
        var id = UUID()
        var text: String
        var done = false
    }

    private static let key = "home.todos"
    private(set) var items: [Todo] = []
    /// The add field's text while it is open; nil when closed.
    var draft: String?

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let stored = try? JSONDecoder().decode([Todo].self, from: data) {
            items = stored
        }
    }

    var openCount: Int { items.filter { !$0.done }.count }

    func add(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        items.insert(Todo(text: trimmed), at: 0)
        save()
    }

    func toggle(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].done.toggle()
        // Done items sink below open ones.
        items.sort { !$0.done && $1.done }
        save()
    }

    func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

/// The Home tab's weather (Open-Meteo, free for non-commercial apps, no key). The user types a
/// city; only that name (once) and its coordinates (every 30 minutes) are sent. No location access.
@MainActor
@Observable
final class WeatherStore {
    private static let placeKey = "home.weather.place"

    private(set) var place: WeatherPlace?
    private(set) var weather: IslandWeather?
    private(set) var error: String?
    /// The city field's text while it is open; nil when closed.
    var draft: String?

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var fetchedAt: Date?

    init() {
        if Demo.isOn { place = Demo.place; return }
        if let data = UserDefaults.standard.data(forKey: Self.placeKey) {
            place = try? JSONDecoder().decode(WeatherPlace.self, from: data)
        }
    }

    /// Starts the 30-minute refresh (cheap: one small request).
    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(30 * 60))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    /// Looks the city up and saves it.
    func choose(_ name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let found: WeatherPlace
        do { found = try await Self.find(trimmed) } catch { self.error = error.localizedDescription; return }
        error = nil
        place = found
        weather = nil
        if let encoded = try? JSONEncoder().encode(found) { UserDefaults.standard.set(encoded, forKey: Self.placeKey) }
        await refresh(force: true)
    }

    func refresh(force: Bool = false) async {
        guard let place else { return }
        if !force, let fetchedAt, Date().timeIntervalSince(fetchedAt) < 25 * 60 { return }
        guard let parsed = await Self.forecast(place) else {
            if weather == nil { error = "Weather unavailable" }
            return
        }
        error = nil
        weather = parsed
        fetchedAt = Date()
    }

    /// The weather in words: for the saved city, or for another one without saving it.
    func report(city: String? = nil) async throws -> String {
        var now = weather
        if let city {
            now = await Self.forecast(try await Self.find(city))
        } else {
            guard place != nil else { throw ToolFailure("I do not know your city yet. Say it, like \"weather in Pune\", or set it in the Home tab's weather.") }
            await refresh()
            now = weather
        }
        guard let now else { throw ToolFailure("The weather is not available right now.") }
        var text = "\(now.place): \(Int(now.temperature.rounded()))°C, \(IslandWeather.describe(now.code).text.lowercased())."
        if let today = now.today { text += " Today \(Int(today.low.rounded()))° to \(Int(today.high.rounded()))°." }
        if now.days.count > 1 { text += " Tomorrow \(IslandWeather.describe(now.days[1].code).text.lowercased()), up to \(Int(now.days[1].high.rounded()))°." }
        return text
    }

    private static func find(_ name: String) async throws -> WeatherPlace {
        var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        components.queryItems = [.init(name: "name", value: name), .init(name: "count", value: "1"),
                                 .init(name: "language", value: "en"), .init(name: "format", value: "json")]
        guard let data = await get(components.url) else { throw ToolFailure("No connection") }
        guard let found = WeatherPlace.parse(data) else { throw ToolFailure("No city called \(name)") }
        return found
    }

    private static func forecast(_ place: WeatherPlace) async -> IslandWeather? {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            .init(name: "latitude", value: String(format: "%.3f", place.latitude)),
            .init(name: "longitude", value: String(format: "%.3f", place.longitude)),
            .init(name: "current", value: "temperature_2m,weather_code,is_day"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min"),
            .init(name: "timezone", value: "auto"), .init(name: "forecast_days", value: "5"),
        ]
        guard let data = await get(components.url) else { return nil }
        return IslandWeather.parse(data, place: place.name)
    }

    private static func get(_ url: URL?) async -> Data? {
        guard let url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("Chirkut/0.1", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
}
