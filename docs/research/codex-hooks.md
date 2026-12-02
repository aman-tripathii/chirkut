# Codex hooks (verified 2026-12-02 against codex-cli 0.169.0)

Source: the openai/codex repository at tag `rust-v0.169.0`, read directly. Installed binary:
`/opt/homebrew/Caskroom/codex/0.169.0/bin/codex`; `codex features list` shows `hooks  stable  true`.

## Where hooks live

- `~/.codex/hooks.json` (or `$CODEX_HOME/hooks.json`), shape `{"description"?, "hooks": {...}}`.
  The root denies unknown fields (`HooksFile`, `config/src/hook_config.rs`).
- Also accepted: a `[hooks]` table in `config.toml`. Chirkut uses only hooks.json, so it never
  edits `config.toml`.
- Event groups use Claude Code's shape: `{"matcher"?, "hooks": [{"type": "command", "command",
  "timeout"}]}` (`protocol/src/hooks.rs`). Default timeout 600 s; SessionEnd is clamped short.

## Trust

A user hook runs only when it is trusted: its hash must match `trusted_hash` in the hook state
(`hooks/src/engine/discovery.rs`, `hook_trust_status`). Untrusted or modified hooks are listed
but skipped. The user trusts them in Codex with `/hooks`. **Chirkut never writes trust state**:
that review step is Codex's protection, and the user owns it. The desktop app has the same
review under Settings > Hooks > User config (Trust all).

Chirkut can still *read* whether its hooks are trusted: the key is
`<hooks.json path>:<event label>:<group>:<handler>` and the hash is `sha256:` + hex SHA-256 of the
sorted compact JSON `{event_name, matcher?, hooks: [{type, command, timeout, async}]}`
(`hook_hash` + `config/src/fingerprint.rs` `version_for_toml`). Verified 2026-12-02: all five
recomputed hashes matched the entries Codex wrote on the owner's Mac.

## Events

PreToolUse, PermissionRequest, PostToolUse, PreCompact, PostCompact, SessionStart, SessionEnd,
UserPromptSubmit, SubagentStart, SubagentStop, Stop, Interrupt, Pre/PostModelRequest. No
Notification event. Inputs carry `session_id`, `cwd`, `hook_event_name`, `permission_mode`,
`model`, `turn_id`; Stop carries `last_assistant_message` (`hooks/schema/generated/*.json`).

## PermissionRequest

- Tool names and inputs (`core/src/tools/approvals.rs`): shell commands arrive as `Bash`
  `{command, description?}`; file edits as `apply_patch` `{command: <patch text>}`; also
  `write_stdin` `{chars, ...}`, `request_permissions` `{reason, permissions}`, and MCP tools.
- Reply: `{"hookSpecificOutput": {"hookEventName": "PermissionRequest", "decision":
  {"behavior": "allow"|"deny", "message"?}}}`.
- **`updatedInput`, `updatedPermissions` or `interrupt: true` make the reply invalid**
  (`output_parser.rs`, `unsupported_permission_request_hook_specific_output`). An invalid or
  failed hook gives no decision, and Codex shows its own approval prompt. So no "Always allow"
  and no answer rewriting for Codex; `HookDecision.compatible(with: .codex)` enforces this at the
  single point every decision passes (`ApprovalQueue.finish`).

## How Chirkut tells agents apart

Codex's entries run `chirkut-hook --agent codex`, which adds `"chirkut_agent": "codex"` to the
event before forwarding it. Claude Code's entries are unchanged and untagged.

## The hook holds Codex's own prompt back (and app-server)

- `request_approval` runs PermissionRequest hooks first and awaits them; only with no decision
  does Codex ask the user (core/src/tools/approvals.rs). So while a Chirkut card waits, Codex
  shows no prompt. Chirkut's entry therefore carries `statusMessage` ("Waiting for your answer
  in Chirkut (notch)"), which Codex displays meanwhile. `statusMessage` is part of the trust
  hash, so adding it makes Codex ask once to trust that hook again.
- Since 0.16x the terminal `codex` runs its threads in a shared daemon reachable at
  `~/.codex/app-server-control/app-server-control.sock` (WebSocket JSON-RPC; requests go to
  every subscriber, first answer wins, `serverRequest/resolved` closes the other side). That
  would give parallel approvals, questions, replies, interrupt and compact.
- **The Codex desktop app does not use it**: it runs a private `codex app-server` child (seen
  2026-12-02: ChatGPT.app/Contents/Resources/codex-cli/.../codex app-server, no control socket).
  So for desktop-app sessions hooks remain the only channel.
