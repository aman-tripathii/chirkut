# Mac agents: Max, agent-desktop, Fazm (read 2026-12-02)

Licences: **Max MIT** (Swift 6, CLT, macOS 26: the closest stack to Chirkut), **agent-desktop
Apache-2.0** (Rust CLI / MCP), **Fazm: no LICENSE file** (README says MIT): ideas only.

## Max (FlayrLabs/max @ bf3ed2b)
- Loop (AgentLoop.swift): stream a turn, run tool calls, append results, repeat; cap 30. Raw
  Anthropic SSE with `input_schema` tools; OpenAI SSE with `tool_calls`, reused for Ollama (and
  so for llama-server). Screenshots ride in a follow-up user message on OpenAI.
- Context: keep only the newest 2 screenshots (`pruneImages`), cut tool output at 20 KB.
- `repairedTurns` (f462ec3): a synthetic error result for any orphaned tool call, else
  Anthropic answers 400 forever.
- Tools: exec, applescript, read/write file, see_screen (`screencapture -x -l <window>`, 1500 px
  JPEG q0.7), read_screen_text (AX walk of the focused window, depth 24, 60 children, node budget).
- AppleScript -1743 (Automation not yet granted): wait 3 s, retry once. ATS blocked plain HTTP
  to local Ollama: `NSAllowsLocalNetworking` (8e884b9).

## agent-desktop (vercel-labs/agent-desktop @ 3f4e8f8)
- No model inside: snapshots of the accessibility tree as JSON with refs scoped to the snapshot
  (`@s8f3k2p9:e8`); a ref resolves only if exactly one live element matches role + stable name /
  description / id (values and bounds never count); else STALE_REF or AMBIGUOUS.
- Headless by default (AX actions, no cursor, no focus theft). Click ladder: AXPress, AXOpen,
  select in container, AXConfirm; CGEvent click only in headed mode after raising the exact
  window. Typing via AXSelectedText. Waits up to 5 s for visible / stable / enabled.
- Every AX call gets `AXUIElementSetMessagingTimeout`; Chromium / Electron trees woken with
  AXManualAccessibility / AXEnhancedUserInterface. Blocks Cmd-Q and similar combos; withholds
  secure fields. Results say delivered or not, retry-safe or not.
- Lessons: -25202 means stale element, not hung app; the request API never adds a new app to the
  Accessibility list, so open the pane with a guide; re-check Screen Recording on every use.

## Fazm (mediar-ai/fazm @ 752c3a6, ideas only)
- Delegates the loop to Claude Agent SDK / Codex over ACP; tools as MCP servers (own tools,
  Playwright extension mode for Chrome, a separate macos-use server).
- Routing by surface in the prompt (native app vs local Chrome vs remote desktop); IME text via
  clipboard paste; per-tool watchdogs; at most 20 screenshots per session; approval modes off /
  destructive / always with a 300 s timeout.
- Lessons: a hung tool stalls the loop (abort and replay into a fresh session); `tccutil reset`
  cannot clear your own Screen Recording entry on macOS 15+; **on macOS 26 an animated setFrame on
  a floating panel can crash: use animate:false**.
