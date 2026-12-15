# The assistant: plan (draft for the owner, 2026-12-02)

Goal: Chirkut's assistant works like Mirai (docs/research/mirai-findings.md): you ask, your Mac
does it, on device first, quickly, and every action can be undone. Built from Max's loop (MIT),
agent-desktop's accessibility model (Apache-2.0, ported to Swift) and Fazm's ideas.

## Rules (from Mirai)

1. Operations before pixels: Mac APIs and AppleScript / Shortcuts first, accessibility actions
   second, screenshots last.
2. Reversible: snapshot before overwriting; an undo log; act on clear requests, ask when context
   is missing or the change matters.
3. Fast: a "heard you" sign at once in the notch; results as one short line with the time taken.
4. Say when anything leaves the Mac (cloud provider in use).
5. "From now on..." becomes a saved, reviewable preference.

## Steps

**A. The loop** (Max's shape, written for Chirkut). **Done 2026-12-02** (AgentCore, AgentWire, AgentChatProvider). One tool-calling loop over the existing
providers: Anthropic and OpenAI-format clouds, and llama-server locally (OpenAI tool calls).
Cap 25 steps; repair orphaned tool calls before each send; cut
tool output at 20 KB (correction 2026-12-15: the plan said "keep the newest 2 screenshots", but
no image ever reaches a model; messages are text only); a timeout per tool. Progress shows in the island as a step checklist (the
Agents tab already draws one).

**B. Read-only tools** (auto-run). **Done 2026-12-02**, live: Qwen3.5 0.8B through llama-server streamed a spotlight_search call: front app and window list, read the front window's text (AX
walk), Vision OCR of a capture of the screen (correction 2026-12-15: the text only, with no
positions, and the image is not kept or sent; the plan said "1500 px JPEG"), clipboard read,
Spotlight search, recent files, current time, calendar events.

**C. Safe actions** (confirm in the notch with the existing approval cards). **Done 2026-12-03**; calendar events left out (Chirkut's Calendar permission promises read only): open an app, file or
URL; copy to clipboard; create a note, reminder or calendar event; run a named Shortcut;
AppleScript for Mail / Music / Finder with the -1743 wait-and-retry. Each records how to undo it.

**D. Accessibility actions** (agent-desktop's model in Swift). **Done 2026-12-03** (UIModel, UITools: ui_snapshot, ui_click, ui_type, ui_press_keys; headless, no pointer clicks; typing is undoable; stale refs and blocked shortcuts are refused before the card; the menu bar is not walked yet): snapshot of an app's interactive
elements with refs; click (AX ladder), type (AXSelectedText), with strict re-identification,
messaging timeouts, blocked key combos, and never a secure field. Needs the Accessibility
permission, asked when first used with a guide to the pane.

**E. Voice** (Phase 3). **Done 2026-12-03** (VoiceInput: macOS 26 SpeechAnalyzer + SpeechTranscriber, on device; hold ⌃⌥V or the Chat mic; language and Apple model download in Settings, Assistant; a 60 s cap). A Carbon hot key with press and release replaces the planned bare modifier key: it needs no Accessibility or Input Monitoring permission.

**F. Browser** (Phase 5). **Done 2026-12-03** (repo ~/Documents/chirkut-chrome, extension ID kaaojnnanifdniijiigilebgbamlfacg; BrowserBridge + chirkut-browser-host here; tools browser_tabs, browser_read_page, browser_snapshot, browser_click, browser_type; Chrome, Brave, Edge, Arc; main frame only, iframes not yet): the Chrome extension exposes page snapshots with refs in the same shape
as D.

Not in v1: a free-form shell tool.

## Open choices for the owner

- uzu (Mirai's MIT engine) vs llama-server: benchmark on this Mac first (downloads uzu and a
  converted model).
- Which model is the default "brain": tool calling needs more than 0.8B; the catalogue's
  recommended 9B fits this M5 comfortably.
