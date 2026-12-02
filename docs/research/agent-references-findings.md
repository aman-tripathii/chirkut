# What the coding-agent projects teach (read 2026-12-02)

coucou and claude-remote-approver and claude-hud are MIT; OpenBar and NotchBar are GPL-3.0 (ideas
only unless ledgered). OpenBar is nearly the same design as Chirkut; its docs/terminal-hosts.md
and docs/codex-sessions.md answer most open questions. References are commits and files there.

## Confirmations of choices already made

- Stop as a lone Escape only where it can be sent alone (iTerm, tmux; OpenBar adds zellij,
  WezTerm, kitty, Alacritty). OpenBar verified Terminal.app: Escape plus the forced Return arrives
  as Option-Return, breaking the line without stopping the turn. Compact types `/compact` only
  while idle.
- Codex trust read by recomputing Codex's hash, never written (OpenBar HookTargets.swift).
- A pretend approval card as the onboarding test (coucou), and "Allow all" only for requests that
  pass the risk check (OpenBar docs/permission-queue.md).
- On timeout or failure, output nothing so the agent asks itself; never fall back to deny
  (coucou 2c76370, remote-approver 57106b1). Uninstall removes only our entries (coucou 6ed8fa9).

## Worth doing, ranked

1. **Stale cards by the hook's own connection.** A read source on the hook socket fd: EOF means
   the hook process went away (answered in the terminal, or killed). Plus peer pid alive checks
   (coucou HookServer.swift, OpenBar ClaudeHookServer.swift). Faster and surer than inferring
   from later events.
2. **Codex through app-server** (`~/.codex/app-server-control/app-server-control.sock`,
   WebSocket JSON-RPC): questions, replies (`turn/start`, `turn/steer`), interrupt
   (`turn/interrupt`), compact (`thread/compact/start`), `acceptForSession`, and
   `serverRequest/resolved` when the terminal answers first. Note from OpenBar: while a Codex
   PermissionRequest hook waits, the Codex TUI shows no prompt at all. Keep hooks as fallback.
   Codex usage numbers: app-server `account/rateLimits/read` (coucou).
3. **Usage without a terminal.** NotchBar says only the terminal Claude runs a status line
   (unverified). OpenBar asks Claude itself: `claude --print --input-format stream-json` with
   hooks disabled, control requests `initialize` then `get_usage` (same data as /usage). Also
   merge each window so an older reading never moves a gauge back (coucou 537505b).
4. **Stop polish.** Never while a card waits (Chirkut already hides it then); hold to stop; show
   "Stopped by you" until the next turn. Native stop from a card: deny with `interrupt: true`.
5. **Installer safety.** Preview the exact change, refuse to write if the file changed since the
   preview (compare bytes or hash), and refuse if the backup fails (coucou).
6. **Replies.** Bracketed paste (ESC[200~ ... ESC[201~) so line breaks stay text; Ghostty 1.4+
   has tty scripting (`terminals of tab`, `input text`); VS Code / Cursor need a small bridge
   extension (OpenBar's listens on a user-only socket and calls `sendText`; must support
   Restricted Mode).
7. **Permission text.** Flag hidden or bidi Unicode in commands and require review (OpenBar
   73fd6251); never auto-approve ExitPlanMode or reads of secret files (coucou 77e600f); cap
   pending cards and hand extras to the terminal.

## Pitfalls seen in their history

- One session's Stop or SessionEnd cleared a sibling session's card (coucou 5652ea8).
- Claude's internal forks run tools under a new agent id with no subagent events: phantom
  running subagents (OpenBar 11424bcd).
- Idle auto-compaction looked like a new prompt (OpenBar 7ba8e2df); an interrupted turn fires no
  Stop (NotchBar reads "[Request interrupted by user]" from the transcript).
- A hook interpreter error exited 2 and blocked every prompt (coucou 50c26eb): the hook must
  always exit 0.
