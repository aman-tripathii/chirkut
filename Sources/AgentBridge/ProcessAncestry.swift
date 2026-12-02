import Darwin
import Foundation

/// One process in a parent chain.
public struct ProcessEntry: Equatable, Sendable {
    public let pid: pid_t
    /// The kernel's short command name (`p_comm`, at most 16 characters).
    public let name: String

    public init(pid: pid_t, name: String) {
        self.pid = pid
        self.name = name
    }
}

/// Where a hook call came from: the chain from `chirkut-hook` up to launchd, captured while the
/// hook was still connected (its parents are only reachable while it is alive).
public struct HookOrigin: Equatable, Sendable {
    /// `chirkut-hook` first, then its parent, and so on.
    public let chain: [ProcessEntry]

    public init(chain: [ProcessEntry]) {
        self.chain = chain
    }

    static let shells: Set<String> = ["sh", "bash", "zsh", "dash", "fish", "ksh", "tcsh", "csh"]

    static func isShell(_ name: String) -> Bool {
        shells.contains(name.hasPrefix("-") ? String(name.dropFirst()) : name)
    }

    /// The agent process: the first ancestor above the hook that is not a shell. Claude Code runs
    /// hook commands through a shell, so this skips that shell and lands on Claude Code itself.
    public var agentPID: pid_t? {
        chain.dropFirst().first(where: { !Self.isShell($0.name) })?.pid
    }
}

/// Reads parent chains from the kernel (`sysctl KERN_PROC_PID`). No entitlements needed for the
/// user's own processes.
public enum ProcessAncestry {
    /// The parent pid and short name of `pid`, or nil if it does not exist.
    public static func info(_ pid: pid_t) -> (parent: pid_t, name: String)? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let name = withUnsafeBytes(of: info.kp_proc.p_comm) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        return (info.kp_eproc.e_ppid, name)
    }

    /// `pid` and its ancestors, stopping at launchd (pid 1) or after `limit` steps.
    public static func chain(from pid: pid_t, limit: Int = 32) -> [ProcessEntry] {
        var entries: [ProcessEntry] = []
        var current = pid
        while current > 1, entries.count < limit, let (parent, name) = info(current) {
            entries.append(ProcessEntry(pid: current, name: name))
            if parent == current { break }
            current = parent
        }
        return entries
    }

    /// True while `pid` exists. `EPERM` still means it exists (someone else's process).
    public static func isAlive(_ pid: pid_t) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }
}
