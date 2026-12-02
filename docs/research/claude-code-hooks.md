# Claude Code hooks: the contract Chirkut codes against

Verified 2026-12-02 (roadmap step 1.3) from two sources:

- **Docs:** https://code.claude.com/docs/en/hooks, /settings, /statusline
- **Binary:** the validation schemas inside the installed Claude Code **v2.1.326**
  (`strings` on `claude.exe`). Where the two agree, the item is marked *both*.

Re-verify when Claude Code's major version changes. `HookEnvelopeTests` and `HookDecisionTests`
pin every field below, so a schema drift shows up as a decoding change, not a silent failure.

## Events Chirkut uses

| Event | Why | Can decide? |
|---|---|---|
| `PermissionRequest` | Show the approval card | Yes: allow or deny |
| `PreToolUse` (matcher `AskUserQuestion`, `ExitPlanMode`) | Show the question or plan card | Yes: allow with `updatedInput` |
| `UserPromptSubmit` | Session went to "working" | Not used for decisions |
| `Notification` | Session is waiting (`notification_type`: `permission_prompt`, `idle_prompt`, `agent_needs_input`, `agent_completed`, ...) | No |
| `Stop` | Session finished its turn | Not used for decisions |
| `SessionStart` / `SessionEnd` | Session appears or goes away | No |

Claude Code has about 35 events in total; the list is in the hooks doc.

## Input (stdin JSON)

Common to every event (docs): `session_id`, `prompt_id`, `transcript_path`, `cwd`,
`scratchpad_dir`, `permission_mode`, `hook_event_name`.
`permission_mode` is one of `default`, `plan`, `acceptEdits`, `auto`, `dontAsk`, `bypassPermissions`.

| Event | Extra fields | Source |
|---|---|---|
| `PermissionRequest` | `tool_name`, `tool_input`, `permission_suggestions`, `mcp_server` (MCP tools only). **No `tool_use_id`.** | both |
| `PreToolUse` | `tool_name`, `tool_input`, `tool_use_id`, `mcp_server` (MCP only) | docs |
| `Notification` | `message`, `title` (optional), `notification_type` | docs |
| `UserPromptSubmit` | `prompt` | docs |
| `Stop` | `stop_hook_active`, `last_assistant_message`, `background_tasks`, `session_crons` | docs |
| `SessionStart` | `source` (`startup`, `resume`, `clear`, `compact`, `fork`), `model`, `session_title` | docs |
| `SessionEnd` | `reason` (`clear`, `resume`, `logout`, `prompt_input_exit`, `other`) | docs |

`permission_suggestions` is an array of `{type, rules: [{toolName, ruleContent}], behavior,
destination}`. Returning entries from it as `updatedPermissions` is how "Always allow" works.

**Correlation:** `PermissionRequest` has no `tool_use_id`, so Chirkut never keys on it. Each hook
invocation is its own socket connection, and the open connection is the pending request.

## Output

Exit codes (docs): `0` with valid JSON applies the JSON. `0` with nothing on stdout is success with
no decision. `2` is a blocking error on events that block, but **is not a decision on
`PermissionRequest`**. Any other code without JSON is a non-blocking error.

### PermissionRequest decision (both)

Binary schema, verbatim:

```
{hookEventName: "PermissionRequest",
 decision: union(
   {behavior: "allow", updatedInput?: Record<string, any>, updatedPermissions?: PermissionUpdate[]},
   {behavior: "deny",  message?: string, interrupt?: boolean})}
```

Wire example:

```json
{"hookSpecificOutput": {"hookEventName": "PermissionRequest",
  "decision": {"behavior": "allow"}}}
```

- `updatedInput` replaces the whole tool input and is re-checked against deny and ask rules.
- `interrupt: true` on deny stops Claude's turn.

### PreToolUse decision (both)

`{hookEventName: "PreToolUse", permissionDecision?: "allow"|"deny"|"ask"|"defer",
permissionDecisionReason?: string, updatedInput?: Record<string, any>, additionalContext?: string}`

### Answering AskUserQuestion (binary)

The docs say "allow" alone is not enough: the hook must return `allow` with `updatedInput`
carrying the answers. The tool's input schema in v2.1.326 has:

```
answers?: Record<string, string>   // "User answers collected by the permission component"
annotations?: ...
```

and its output documents the map as *question text → answer string; multi-select answers are
comma-separated*. So Chirkut returns the original `tool_input` plus
`"answers": {"<question text>": "<label>"}`. `HookDecision.answering(_:with:)` builds it.

## Timeouts

Per-hook `timeout` in **seconds**; default **600** for command hooks (docs). A timed-out
`PreToolUse` hook does not block; the call continues through the normal permission flow (docs).

Chirkut's rule: `chirkut-hook` gives up on its own before Claude Code does, prints nothing and exits
0, so the decision always falls back to Claude Code's own dialog.

## Configuration

```json
{"hooks": {"PermissionRequest": [{"matcher": "*", "hooks": [
  {"type": "command", "command": "<path>/chirkut-hook", "timeout": 600}]}]}}
```

Locations: `~/.claude/settings.json` (user), `.claude/settings.json`, `.claude/settings.local.json`,
managed policy, plugins. Entries merge across levels. Claude Code watches settings files and
reloads hook edits without a restart (docs).

## Status line (both)

```
"rate_limits": {                  // only for claude.ai subscribers, after the first API response
  "five_hour": {"used_percentage": number, "resets_at": number},   // 0-100, Unix seconds
  "seven_day": {"used_percentage": number, "resets_at": number},
  "spend_limit": {...}            // gateway only
}
"cost": {"total_cost_usd", "total_duration_ms", "total_api_duration_ms",
         "total_lines_added", "total_lines_removed"}
```

Each window is optional and disappears once `resets_at` passes.

## Still to confirm with a live session (roadmap 1.4)

1. `PermissionRequest` hook that prints nothing and exits 0: Claude Code shows its normal dialog.
   claude-hud relies on this; the docs do not state it.
2. `PermissionRequest` hook that times out: same fallback.
3. `PermissionRequest` fires in the VS Code extension and the desktop app, not only the terminal.
4. A multi-select AskUserQuestion answer as a comma-separated string is accepted.
