import AgentBridge
import Foundation

// chirkut-hook: the command an agent runs.
//
//   chirkut-hook             hook mode: forwards the event on stdin to Chirkut, prints its decision
//   chirkut-hook statusline  status-line mode: forwards the numbers, prints the terminal's line
//
// FAIL OPEN (CLAUDE.md rule 3): if Chirkut is not running, refuses, times out, or replies with
// anything that is not a JSON object, hook mode prints nothing and exits 0, so the agent shows its
// own prompt. Status-line mode never waits on Chirkut beyond a fraction of a second.

let input = FileHandle.standardInput.readDataToEndOfFile()

if CommandLine.arguments.dropFirst().first == "statusline" {
    // Tell Chirkut, but never hold up the terminal: no reply is expected.
    if let event = HookClient.statusEvent(from: input) {
        _ = HookClient.exchange(payload: event, timeout: 0.3)
    }
    // The user's own status line, if Chirkut replaced one; otherwise a compact line of our own.
    if let original = StatusLineChain.runOriginal(input: input) {
        FileHandle.standardOutput.write(original)
    } else if let status = try? JSONDecoder().decode(JSONValue.self, from: input) {
        FileHandle.standardOutput.write(Data(StatusSnapshot(status).terminalLine.utf8))
    }
    exit(0)
}

// Hook mode. `--agent <name>` (e.g. codex) tags the event for the app; Claude Code passes none.
let arguments = Array(CommandLine.arguments.dropFirst())
let agent = arguments.firstIndex(of: "--agent").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }

// 570 s stays under Claude Code's 600 s default hook timeout, and over the server's
// 540 s pending timeout, so the server always gives up first and closes cleanly.
if let reply = HookClient.exchange(payload: HookClient.tagged(input, agent: agent), timeout: 570) {
    FileHandle.standardOutput.write(reply)
}
exit(0)
