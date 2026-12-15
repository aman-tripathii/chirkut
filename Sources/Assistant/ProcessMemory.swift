import Darwin
import Foundation

/// How much memory a process holds: the larger of its footprint and its resident size, the figure
/// Activity Monitor shows as Memory.
public enum ProcessMemory {
    public static func bytes(pid: pid_t = getpid()) -> Int64? {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        guard status == 0 else { return nil }
        return Int64(max(info.ri_phys_footprint, info.ri_resident_size))
    }

    /// The local model server Chirkut runs, if one is up.
    @MainActor public static var modelServer: pid_t? {
        guard let text = try? String(contentsOf: LlamaServer.childFile, encoding: .utf8), let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              kill(pid, 0) == 0 else { return nil }
        return pid
    }
}
