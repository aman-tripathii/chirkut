import AgentBridge
import AppKit
import Foundation

/// Raises a session's exact terminal tab and types replies into it.
///
/// Terminal and iTerm through their AppleScript dictionaries (tab matched by tty), tmux through
/// its own CLI (pane matched by tty). Anything else is brought forward as an app. macOS asks once
/// per terminal app for Automation permission (Info.plist explains why).
@MainActor
enum TerminalController {
    enum ReplyError: Error, Equatable, LocalizedError {
        case unsupported
        case notFound
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .unsupported: "Replies work in Terminal, iTerm and tmux. Open the session to answer it there."
            case .notFound: "That terminal tab was not found. It may have closed."
            case .failed(let reason): "Could not send the reply: \(reason)"
            }
        }
    }

    static func target(for origin: HookOrigin?) -> TerminalTarget {
        guard let origin else { return .unknown }
        let tty = origin.agentPID.flatMap(ProcessAncestry.tty(of:))
        let host = AttentionPresenter.app(for: origin)?.bundleIdentifier
        return TerminalTarget.resolve(chainNames: origin.chain.map(\.name), tty: tty, hostBundleID: host)
    }

    /// The session's exact tab where possible; otherwise its app.
    static func focus(_ origin: HookOrigin?) {
        let target = target(for: origin)
        switch target {
        case .terminal, .iTerm:
            if let script = TerminalScripts.focusScript(target), run(script) == "true" { return }
        case .tmux(let tty, _):
            if let pane = tmuxPane(tty: tty) {
                _ = tmux(["select-window", "-t", pane])
                _ = tmux(["select-pane", "-t", pane])
            }
        case .appOnly, .unknown:
            break
        }
        AttentionPresenter.focus(origin)
    }

    /// Types `text` into the session and presses Return.
    static func reply(_ text: String, to origin: HookOrigin?) -> Result<Void, ReplyError> {
        let target = target(for: origin)
        switch target {
        case .terminal, .iTerm:
            guard let script = TerminalScripts.replyScript(target, text: text) else { return .failure(.unsupported) }
            switch run(script) {
            case "true": return .success(())
            case "false": return .failure(.notFound)
            default: return .failure(.failed("the terminal did not answer (is Automation allowed in System Settings?)"))
            }
        case .tmux(let tty, _):
            guard let pane = tmuxPane(tty: tty) else { return .failure(.notFound) }
            let line = TerminalScripts.singleLine(text)
            guard tmux(["load-buffer", "-b", "chirkut", "-"], input: line) != nil,
                  tmux(["paste-buffer", "-b", "chirkut", "-d", "-p", "-t", pane]) != nil,
                  tmux(["send-keys", "-t", pane, "Enter"]) != nil
            else { return .failure(.failed("tmux refused the paste")) }
            return .success(())
        case .appOnly, .unknown:
            return .failure(.unsupported)
        }
    }

    static let iTermBundleID = "com.googlecode.iterm2"

    /// Opens a new iTerm window (or Terminal when iTerm is not installed) and types `command`.
    static func openNewWindow(command: String) -> Result<Void, ReplyError> {
        let iTerm = NSWorkspace.shared.urlForApplication(withBundleIdentifier: iTermBundleID) != nil
        switch run(TerminalScripts.newWindowScript(iTerm: iTerm, command: command)) {
        case "true": return .success(())
        default: return .failure(.failed("\(iTerm ? "iTerm" : "Terminal") did not open (is Automation allowed in System Settings?)"))
        }
    }

    /// Interrupts the agent's current turn: one Escape, as if pressed in the terminal.
    static func interrupt(_ origin: HookOrigin?) -> Result<Void, ReplyError> {
        let target = target(for: origin)
        switch target {
        case .iTerm:
            guard let script = TerminalScripts.interruptScript(target) else { return .failure(.unsupported) }
            switch run(script) {
            case "true": return .success(())
            case "false": return .failure(.notFound)
            default: return .failure(.failed("iTerm did not answer (is Automation allowed in System Settings?)"))
            }
        case .tmux(let tty, _):
            guard let pane = tmuxPane(tty: tty) else { return .failure(.notFound) }
            return tmux(["send-keys", "-t", pane, "Escape"]) != nil ? .success(()) : .failure(.failed("tmux refused the key"))
        case .terminal, .appOnly, .unknown:
            return .failure(.unsupported)
        }
    }

    // MARK: - Running things

    /// Runs AppleScript; returns its string result, or nil on error.
    private static func run(_ source: String) -> String? {
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else { return nil }
        let result = script.executeAndReturnError(&error)
        guard error == nil else { return nil }
        return result.stringValue ?? (result.booleanValue ? "true" : "false")
    }

    private static let tmuxPath: String? = ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }

    /// Runs tmux; returns stdout, or nil if tmux is missing or fails.
    private static func tmux(_ arguments: [String], input: String? = nil) -> String? {
        guard let path = tmuxPath else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let output = Pipe()
        let stdin = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = stdin
        do { try process.run() } catch { return nil }
        if let input { stdin.fileHandleForWriting.write(Data(input.utf8)) }
        try? stdin.fileHandleForWriting.close()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }

    /// The pane id ("%3") whose tty matches.
    private static func tmuxPane(tty: String) -> String? {
        guard let list = tmux(["list-panes", "-a", "-F", "#{pane_tty} #{pane_id}"]) else { return nil }
        for line in list.split(separator: "\n") {
            let fields = line.split(separator: " ")
            if fields.count == 2, String(fields[0]) == tty { return String(fields[1]) }
        }
        return nil
    }
}
