# More coding agents: Kiro, Cursor, VS Code, Copilot, Gemini, Windsurf (2026-12-04)

Verified from the vendors' docs on 2026-12-04. Each tool's hook format differs; `chirkut-hook
--agent <name>` translates to the Claude-shaped event the app understands (AgentWire).

| Tool | Hook that can wait for Allow/Deny | Status in Chirkut |
|---|---|---|
| Kiro CLI / IDE | PermissionRequest, fires only when Kiro would prompt; `timeout: 0` = no limit | Built: approvals + session start/stop |
| Cursor agent | beforeShellExecution allow/deny, fires for every command; "ask" unreliable | Built: status only (no blocking hooks) |
| VS Code Copilot agent | preToolUse (preview); a timeout falls back to normal permissions | Not yet |
| GitHub Copilot CLI | permissionRequest (CLI only); 30 s default timeout, fail-open | Not yet |
| Gemini CLI | BeforeTool allow/deny, no ask; replaced by Antigravity CLI for free users (June 2026) | Not planned |
| Windsurf | Docs now redirect to Devin; unverifiable | Not planned |

## Kiro (kiro.dev/docs/hooks, updated Nov 2026)

- File: `{"version":"v1","hooks":[{"name","trigger","matcher?","action":{"type":"command","command"},"timeout"}]}`.
- Global folder `~/.kiro/hooks/` is documented for Kiro CLI V3 only; Kiro IDE reads `.kiro/hooks/` per
  project. Chirkut writes `~/.kiro/hooks/chirkut.json` (its own file; Disconnect deletes it).
- Triggers used (all confirmed): SessionStart, PermissionRequest, Stop, SessionEnd. Not used:
  PreToolUse (exit 0 lets the tool run), Prompt Submit and Post Tool Use (names not confirmed).
- PermissionRequest stdin: `hook_event_name, cwd, session_id, tool_name, tool_input, permission{capability,
  resource, command, paths}`. Tools: execute_bash, fs_write, fs_append, str_replace, read_file,
  delete_file, mcp_<server>_<tool>.
- Answer: `{"hookSpecificOutput":{"decision":{"behavior":"allow"|"deny","message"?}}}`. Anything else
  shows Kiro's normal prompt, so a missing Chirkut never approves.

## Cursor (~/.cursor/hooks.json, version 1)

- cursor.com's hook docs redirect to docs.grok.com ("Grok Build") but keep `.cursor/` paths; the
  installed Cursor 3.32 contains the hook event names. Treat the rebrand as unconfirmed.
- Events used: sessionStart, beforeSubmitPrompt, afterShellExecution, afterFileEdit, stop,
  sessionEnd. Session key: `conversation_id`. Folder: `workspace_roots[0]`.
- No beforeShellExecution: it fires for every command (including ones Cursor runs unprompted),
  and an empty answer is fail-open. Approvals stay in Cursor.
- beforeSubmitPrompt gets `{"continue":true}` when Chirkut does not answer.

## VS Code Copilot / Copilot CLI (next)

- Files: `~/.copilot/hooks/*.json` (user), `.github/hooks/*.json` (repo). Shape:
  `{"version":1,"hooks":{"preToolUse":[{"type":"command","command","timeoutSec"}]}}`.
- CLI permissionRequest answer: `{"behavior":"allow"|"deny","message"?}`; preToolUse answer:
  `{"permissionDecision":"allow"|"deny"|"ask"}`. Default timeout 30 s, fail-open on timeout.

## Claude Code inside VS Code or Cursor

Same hooks as the terminal. Observed in the Claude Code extension inside Cursor:
`CLAUDE_CODE_ENTRYPOINT=claude-vscode` (also in Cursor), `__CFBundleIdentifier` = the editor's
bundle id, `VSCODE_PID`; `TERM_PROGRAM` unset.
