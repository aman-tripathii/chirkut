import AgentBridge
import Foundation

// chirkut-hook: the command an agent's hook runs. It forwards the event on stdin to Chirkut and
// prints Chirkut's decision on stdout.
//
// FAIL OPEN (CLAUDE.md rule 3): if Chirkut is not running, refuses, times out, or replies with
// anything that is not a JSON object, print nothing and exit 0. The agent then shows its own prompt.
//
// 570 s stays under Claude Code's 600 s default hook timeout, and over the server's 540 s pending
// timeout, so the server always gives up first and closes cleanly.

let input = FileHandle.standardInput.readDataToEndOfFile()
if let reply = HookClient.exchange(payload: input, timeout: 570) {
    FileHandle.standardOutput.write(reply)
}
exit(0)
