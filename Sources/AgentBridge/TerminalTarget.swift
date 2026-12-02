import Darwin
import Foundation

/// Where a session's terminal is, precisely enough to raise its tab and type into it.
///
/// Built from the hook call's parent chain: the agent's controlling tty, whether a tmux server
/// sits in the chain, and the app hosting it. Ideas from OpenBar's terminal hosts (GPL; behaviour
/// only, no code).
public enum TerminalTarget: Equatable, Sendable {
    /// Terminal.app tab, matched by tty.
    case terminal(tty: String)
    /// iTerm2 session, matched by tty.
    case iTerm(tty: String)
    /// A tmux pane, matched by tty.
    case tmux(tty: String, hostBundleID: String?)
    /// An app we can bring forward but not type into (VS Code, Cursor, Warp...).
    case appOnly(bundleID: String)
    case unknown

    public static let terminalBundleID = "com.apple.Terminal"
    public static let iTermBundleID = "com.googlecode.iterm2"

    /// True when Chirkut can deliver a typed reply.
    /// Whether a lone Escape (Claude Code's and Codex's interrupt) can be sent. Terminal.app's
    /// scripting only types whole lines with Return, so it cannot.
    public var acceptsInterrupt: Bool {
        switch self {
        case .iTerm, .tmux: true
        case .terminal, .appOnly, .unknown: false
        }
    }

    public var acceptsReplies: Bool {
        switch self {
        case .terminal, .iTerm, .tmux: true
        case .appOnly, .unknown: false
        }
    }

    /// Decides the target. Pure: tests feed it fake chains.
    /// - Parameters:
    ///   - chainNames: process names from the hook up (as in `HookOrigin.chain`).
    ///   - tty: the agent's controlling terminal, e.g. "/dev/ttys003", if any.
    ///   - hostBundleID: the regular app found in the chain, if any.
    public static func resolve(chainNames: [String], tty: String?, hostBundleID: String?) -> TerminalTarget {
        let inTmux = chainNames.contains { $0.hasPrefix("tmux") }
        if let tty, inTmux { return .tmux(tty: tty, hostBundleID: hostBundleID) }
        switch (hostBundleID, tty) {
        case (terminalBundleID?, let tty?): return .terminal(tty: tty)
        case (iTermBundleID?, let tty?): return .iTerm(tty: tty)
        case (let bundle?, _): return .appOnly(bundleID: bundle)
        default: return .unknown
        }
    }
}

extension ProcessAncestry {
    /// The controlling terminal of `pid` as a device path ("/dev/ttys003"), or nil if it has none.
    public static func tty(of pid: pid_t) -> String? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let device = info.kp_eproc.e_tdev
        guard device != UInt32.max, device != 0, let name = devname(dev_t(device), S_IFCHR) else { return nil }
        return "/dev/" + String(cString: name)
    }
}

/// The scripts and commands that act on a target. Pure text, so tests check the exact output.
public enum TerminalScripts {
    /// Escapes text for an AppleScript string literal.
    static func quote(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// Replies go in as one line: in an agent's prompt, a newline sends early.
    public static func singleLine(_ text: String) -> String {
        text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// AppleScript that selects the tab or session on `tty` and brings its window forward.
    public static func focusScript(_ target: TerminalTarget) -> String? {
        switch target {
        case .terminal(let tty):
            return """
            tell application "Terminal"
                repeat with w in windows
                    repeat with t in tabs of w
                        if tty of t is \(quote(tty)) then
                            set selected of t to true
                            set index of w to 1
                            activate
                            return true
                        end if
                    end repeat
                end repeat
            end tell
            return false
            """
        case .iTerm(let tty):
            return """
            tell application "iTerm2"
                repeat with w in windows
                    repeat with t in tabs of w
                        repeat with s in sessions of t
                            if tty of s is \(quote(tty)) then
                                select w
                                tell t to select
                                tell s to select
                                activate
                                return true
                            end if
                        end repeat
                    end repeat
                end repeat
            end tell
            return false
            """
        case .tmux, .appOnly, .unknown:
            return nil
        }
    }

    /// AppleScript that sends one Escape, without Return, to the iTerm session on `tty`.
    public static func interruptScript(_ target: TerminalTarget) -> String? {
        guard case .iTerm(let tty) = target else { return nil }
        return """
        tell application "iTerm2"
            repeat with w in windows
                repeat with t in tabs of w
                    repeat with s in sessions of t
                        if tty of s is \(quote(tty)) then
                            tell s to write text (character id 27) newline no
                            return true
                        end if
                    end repeat
                end repeat
            end repeat
        end tell
        return false
        """
    }

    /// AppleScript that types `text` and presses Return in the tab or session on `tty`.
    public static func replyScript(_ target: TerminalTarget, text: String) -> String? {
        let line = quote(singleLine(text))
        switch target {
        case .terminal(let tty):
            return """
            tell application "Terminal"
                repeat with w in windows
                    repeat with t in tabs of w
                        if tty of t is \(quote(tty)) then
                            do script \(line) in t
                            return true
                        end if
                    end repeat
                end repeat
            end tell
            return false
            """
        case .iTerm(let tty):
            return """
            tell application "iTerm2"
                repeat with w in windows
                    repeat with t in tabs of w
                        repeat with s in sessions of t
                            if tty of s is \(quote(tty)) then
                                tell s to write text \(line)
                                return true
                            end if
                        end repeat
                    end repeat
                end repeat
            end tell
            return false
            """
        case .tmux, .appOnly, .unknown:
            return nil
        }
    }
}
