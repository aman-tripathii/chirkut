import Darwin
import Foundation

/// How much memory a process holds: the larger of its footprint and its resident size, the figure
/// Activity Monitor shows as Memory.
public enum ProcessMemory {
    public static func bytes(pid: pid_t = getpid()) -> Int64? {
        usage(pid).map { Int64(max($0.ri_phys_footprint, $0.ri_resident_size)) }
    }

    /// Memory the process holds that macOS cannot simply drop: its footprint. A model server maps its weights
    /// from the file, and those clean pages count as resident but are given back under pressure: Gemma 4 E4B's
    /// server was 6.2 GB resident and 1.57 GB footprint (vmmap, 2026-12-15).
    public static func footprint(pid: pid_t = getpid()) -> Int64? {
        usage(pid).map { Int64($0.ri_phys_footprint) }
    }

    /// Energy the process has used since it started, in joules, as macOS counts it (no admin rights needed).
    public static func energyJoules(pid: pid_t = getpid()) -> Double? {
        var info = rusage_info_v6()
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
        }
        return status == 0 ? Double(info.ri_energy_nj) / 1e9 : nil
    }

    private static func usage(_ pid: pid_t) -> rusage_info_v4? {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return status == 0 ? info : nil
    }

    /// The local model server Chirkut runs, if one is up.
    @MainActor public static var modelServer: pid_t? {
        guard let text = try? String(contentsOf: LlamaServer.childFile, encoding: .utf8), let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              kill(pid, 0) == 0 else { return nil }
        return pid
    }
}
