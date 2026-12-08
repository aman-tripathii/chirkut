import Darwin
import Foundation

/// What a model really costs on this Mac, measured here: never a guess from its file size.
public struct ModelStats: Codable, Equatable, Sendable {
    /// From asking for the model to it being ready, from cold.
    public var loadSeconds: Double
    /// From sending a short question to the first word of the answer.
    public var firstWordSeconds: Double
    public var tokensPerSecond: Double
    /// Memory the engine held with the model loaded and one answer written.
    public var memoryBytes: Int64
    public var measured: Date

    public var summary: String {
        String(format: "%.1f GB of memory · first word in %.2f s · %.0f tokens a second", Double(memoryBytes) / 1_073_741_824, firstWordSeconds, tokensPerSecond)
    }
}

/// Kept in the app's preferences, by model id.
public enum ModelStatsStore {
    static let key = "models.stats"

    public static func all(_ defaults: UserDefaults = .standard) -> [String: ModelStats] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([String: ModelStats].self, from: $0) } ?? [:]
    }

    public static func save(_ stats: ModelStats?, for id: String, in defaults: UserDefaults = .standard) {
        var all = all(defaults)
        all[id] = stats
        defaults.set(try? JSONEncoder().encode(all), forKey: key)
    }
}

extension LlamaServer {
    /// Memory the engine process holds now: the larger of what macOS charges it and what it has
    /// resident. A model file is mapped, so the charge alone leaves most of the weights out.
    public func memoryBytes() -> Int64? {
        guard let pid = runningPID else { return nil }
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        guard status == 0 else { return nil }
        return Int64(max(info.ri_phys_footprint, info.ri_resident_size))
    }

    /// Loads `model` from cold, asks one short question and measures. The model in use before is
    /// unloaded by this (one engine runs at a time) and comes back by itself at the next question.
    public func measure(_ model: URL, session: URLSession = .shared) async throws -> ModelStats {
        stop()
        let began = Date()
        let endpoint = try await endpoint(for: model)
        let load = Date().timeIntervalSince(began)

        var request = URLRequest(url: endpoint.baseURL.appendingPathComponent("chat/completions"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(endpoint.key)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": "m", "stream": true, "max_tokens": 120, "temperature": 0,
            "messages": [["role": "system", "content": AssistantInstructions.base], ["role": "user", "content": "Describe the sea in four sentences."]],
        ] as [String: Any])
        let asked = Date()
        var first: Date?, last = Date(), pieces = 0
        let (bytes, _) = try await session.bytes(for: request)
        for try await line in bytes.lines {
            guard line.hasPrefix("data: "), let object = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(6).utf8)) as? [String: Any],
                  let delta = (object["choices"] as? [[String: Any]])?.first?["delta"] as? [String: Any], let text = delta["content"] as? String, !text.isEmpty else { continue }
            if first == nil { first = Date() }
            last = Date()
            pieces += 1
        }
        guard let first, pieces > 1 else { throw Failure.exited("The model gave no answer.") }
        touch()
        return ModelStats(loadSeconds: load, firstWordSeconds: first.timeIntervalSince(asked), tokensPerSecond: Double(pieces - 1) / max(last.timeIntervalSince(first), 0.001),
                          memoryBytes: memoryBytes() ?? 0, measured: Date())
    }
}
