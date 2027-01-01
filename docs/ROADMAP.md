# Chirkut: roadmap

Status: `[ ]` todo · `[~]` in progress · `[x]` done

## Phase 1: the island and Claude Code

The smallest useful app, and the feature nobody else combines with a local assistant.

- [x] 1.1 Package skeleton, NotchShell and AgentBridge targets, tests
- [x] 1.2 Island window: notch geometry, pill fallback, hover to open, follows display changes
- [x] 1.3 Verify Claude Code's hook schema: docs plus the v2.1.326 binary
      ([docs/research/claude-code-hooks.md](research/claude-code-hooks.md)); `HookDecision` encoder
- [x] 1.4 Hook server: Unix socket at `SocketLocation`, 0700 dir (tightened, symlink refused),
      0600 socket, `getpeereid` check, one pending request per connection, 8 MB cap, 5 s read
      timeout, 540 s decision timeout, fail open. 14 socket tests; each security check
      mutation-tested. Wired into the app answering "no decision" until 1.8
- [x] 1.5 `chirkut-hook`: forwards stdin, prints the reply only if it is a JSON object, refuses a
      socket directory others can access, 570 s timeout, always exits 0
- [~] 1.5a Live checks (hooks installed 2026-12-02, Claude Code v2.1.326):
      - [x] Hooks fire from the VS Code extension (`UserPromptSubmit`, `Stop` seen)
      - [x] Headless `-p`: full lifecycle reaches Chirkut (`SessionStart`, `UserPromptSubmit`,
            `PermissionRequest`, `Stop`, `SessionEnd`); no decision = denied, as documented
      - [x] Click-through: a real `claude -p` permission request showed the island card; Allow
            ran the command (the file was created), where no decision had denied it before
      - [ ] Interactive terminal: no output brings up the normal dialog (needs a person watching)
      - [x] VS Code, live: a `PermissionRequest` card and Claude Code's own dialog show at the
            same time; whichever is answered first wins. But a `PreToolUse` question or plan is
            held: Claude Code shows nothing until the hook returns. So questions and plans now
            pass straight through by default (menu toggle to answer them in the notch)
      - [ ] Desktop app fires the hooks
      - [ ] Timeout fallback (needs 1.8, which can hold a request)
      - [ ] Multi-select AskUserQuestion answers (needs 1.9)
- [x] 1.6 Hook installer: order-preserving JSON (`OrderedJSON`), refuse unparseable or odd
      shapes, timestamped backup (never overwritten), atomic write through symlinks, mode kept,
      idempotent, exact uninstall. Hook binary copied to Application Support. Menu: Connect /
      Disconnect Claude Code. `chirkut-cli hooks status|preview|install|uninstall`. 19 tests;
      backup, refusal and symlink guarantees mutation-tested
- [x] 1.7 Session list: `SessionTracker` (idle, working, needs approval / answer / input, done;
      done fades after 15 min, silence after 6 h). New `PostToolUse` hook flips a session back to
      working after a terminal approval. Island: compact status dot + count beside the cutout,
      hover for one row per session with a live timer. NotchShell stays agent-agnostic
      (`IslandItem`). Killed-terminal detection landed in 1.10
- [x] 1.8 Approval card: the island opens on a `PermissionRequest` with the command or a short
      diff, a red badge with the reason for risky requests (`RiskClassifier`, display only), and
      Allow / Deny / Always allow (only when the agent suggests a rule) / Use terminal. A card
      waits 2 min, then the agent's own dialog takes over; it also clears when the session moves
      past it (`PostToolUse` for that exact call, `Stop`, `SessionEnd`). Every non-click path is
      no decision; the timeout path is mutation-tested. Live click-through: see 1.5a
- [x] 1.9 Question card: AskUserQuestion questions as option chips (one click answers a single
      single-choice question; otherwise pick, then Send), descriptions on hover, answers sent as
      `answers: {question: label}` with multi-select comma-joined. Plan card: scrollable plan with
      Approve plan / Keep planning (deny with a reason Claude reads) / Review in terminal.
      `ApprovalQueue` now carries all three kinds. Live checks pending: does allow-with-input
      approve a plan outright, and is a comma-joined multi-select answer accepted (1.5a)
- [x] 1.10 Attention: chime when an agent needs you, pop when one finishes (2 s cooldown, menu
      toggle), 3 s peek on finish. The server reads the hook's pid from the socket
      (`LOCAL_PEERPID`) and walks its parents while it is connected: the agent is the first
      non-shell ancestor, the app the first regular Mac app. Clicking a row activates that app (not
      yet the exact tab); a session whose agent exited is dropped within 10 s (closes the 1.7 gap)
- [x] 1.11 Usage from the status line (no transcripts, no tokens): `chirkut-hook statusline`
      forwards Claude Code's numbers (0.3 s budget, no reply awaited) and prints a compact
      terminal line, or runs the user's own status line if Chirkut replaced one (saved to
      Application Support first, restored byte for byte on uninstall). Island: 5h and 7d gauges
      with reset times; each row shows Claude Code's own cost figure. Rows now carry the session
      title or the last prompt's first line, so several sessions in one project are told apart
- [x] 1.12 Now playing, public APIs only: Music and Spotify through their AppleScript dictionaries
      (MediaKit), polled every 2 s and only while the player already runs (never launches it).
      Compact: note and equalizer beside the cutout when no agent is showing; open: title, artist,
      app icon, previous / play-pause / next. Automation permission asked once per player.
      Follow-up: browser and other players via mediaremote-adapter (BSD-3) behind a fallback
- [x] 1.13a App bundle and DMG without Xcode: `scripts/package.sh` (release arm64 build,
      Info.plist with the Automation usage text, hardened runtime with only the Apple Events
      entitlement, hook and CLI inside, generated placeholder icon, ad-hoc signing, DMG with an
      Applications link). Verified: launches via LaunchServices, socket 0600, bundled hook
      round-trips. Gatekeeper rejects it on other Macs until 1.13b
- [ ] 1.13b Developer ID signing and notarization: needs an Apple Developer account ($99/yr).
      Then `CHIRKUT_SIGN_IDENTITY="Developer ID Application: ..." CHIRKUT_NOTARY_PROFILE=...
      scripts/package.sh`; no code change
- [ ] 1.13c Sparkle updates: needs a host for the appcast and an EdDSA key; decide hosting first
- [ ] 1.13d Settle the bundle id (now `app.chirkut.Chirkut`) (the icon is done: the Chirkut character, 2026-12-07)
      before the first public release

## Phase 1B: coucou parity for coding agents (priority, set 2026-12-02)

The owner's direction: Phase 1 matches coucou (Louis-CFM/coucou, MIT code; its names, character,
icons and sounds are reserved and never copied) in coding-agent features, UI/UX and behaviour.
Source studies 2026-12-02: coucou 0.9.1 (`30109a3`), and OpenBar (GPL-3.0: ideas only, never
code). OpenBar's claim that multi-select answers must be a list was checked against Claude Code
v2.1.326's schema, which turns a list into a comma-joined string: Chirkut's form is valid.
Where Chirkut is already ahead, keep it: approvals for terminal sessions on by default,
pid-based dead-session detection (10 s vs coucou's 12 h silence), per-session cost.
coucou claims that its code does not deliver, so do not copy the claim: exact-tab jump (it is
app-level only), plan approval from the notch (its relay vetoes ExitPlanMode).

Batch A (done):
- [x] Jump-to-session via `NSWorkspace.openApplication` (`activate()` is ignored on macOS 14+
      from a non-active app)
- [x] Step ticker from PostToolUse ("Edited Auth.swift +12 −3", "Ran npm test")
- [x] Last answer on finish from Stop's `last_assistant_message`
- [x] "1 of N" counter on waiting cards
- [x] No finish sound when the session's app is already in front

Batch B (next, by visibility):
- [x] Reply into the session: reply button on a session row opens a small keyable panel under
      the notch; the text goes into the exact terminal tab (Terminal / iTerm by tty via
      AppleScript, tmux via load-buffer + paste-buffer + Enter) as one line, never while a
      dialog is waiting (re-checked at send). VS Code and other apps: no reply button
- [x] Exact tab jump: clicking a row selects the Terminal tab / iTerm session by tty or the tmux
      pane, then falls back to raising the app. tty from `kinfo_proc.e_tdev` (matched `ps` on a
      live claude session). Live checks pending: Automation prompt, a real reply and jump
- [x] Rows show the session's real app icon with the status dot on its corner, hover highlight,
      press feedback on every button (docs/DESIGN.md, adapted from taste-skill)
- [x] Plan approval into a mode: "Approve, accept edits" / "Approve, ask each time" send
      `updatedPermissions [{type: setMode, mode, destination: session}]` (schema and the six mode
      names checked in Claude Code v2.1.326)
- [x] Release a card as soon as the terminal answers it: Claude Code's registry
      (`~/.claude/sessions/<pid>.json`, read every 2 s; `.key` files never opened) going from
      `waiting` to anything else clears that session's cards. Its `name` also gives titles
      (covers the /rename item)
- [x] Inspection gate: a command over 6 lines or 360 characters shows "Show all to approve";
      Allow and Always stay disabled until it is opened. Control characters render as visible
      symbols (␛, ␇, ␡)
- [x] Keyable non-activating island (`canBecomeKey` + `becomesKeyOnlyIfNeeded` +
      `.nonactivatingPanel`; from OpenNotch, MIT): replies are typed in a field under the
      session's row inside the island (the separate reply window is gone)
- [x] Step aside for macOS permission dialogs: before a reply is scripted, the island drops
      behind ordinary windows for 8 s (OpenNotch's `yieldForSystemPrompt` idea)
- [x] Diff card: a "+N −M" chip on a row that edited a file opens the change (LCS line diff, so
      unchanged lines stay context; Write and MultiEdit too), with Open file
- [x] Question card: an "Other…" chip per question opens a typed answer, which wins for that
      question; a single question submits on Enter
- [x] Question card: numbered chips; ⌃⌥1-4 pick in the first unanswered question
- [x] "Answered in VS Code" note (the session's app name) when a card closes because a tool ran,
      the turn ended, or the registry stopped waiting; a newer request is not counted
- [x] Global shortcuts (Carbon hot keys, no Accessibility or Input Monitoring needed), all ⌃⌥:
      A waiting card, T most urgent session's terminal, Space open / close, 1-4 pick an option,
      Return the card's main button (only when enabled, so the full-command gate holds), M mute.
      Menu toggle. Session switching left out: rows are one click away
- [x] Island feel, part 1: cards peek open on arrival (8 s), a countdown bar shows the time left,
      a thin tinted edge marks the kind (orange approval, cyan question / plan), spring motion
- [x] Error state (red) from StopFailure: the reason in plain words, a low chime and a banner
- [ ] Live check: a session that hits its usage limit
- [x] Hook update detection: the menu shows "Update Claude Code connection" whenever installed
      hooks are partial (done in 1.7 / 1.11)
- [x] Context per session row: Claude's percentage from the status line (orange from 80%), or the
      tokens in use from the transcript for VS Code and Cursor sessions (window size unknown there)
- [x] Unanswered-wait reminder: a chime and a peek at 2 and 5 minutes, unless you are in that app
- [x] Quiet: for an hour (⌃⌥Q), on a daily schedule, or while the screen is shared, recorded or mirrored; no sounds, no message banners, no opening by itself
- [x] Mute a project from its row: no sounds, and its cards wait without opening the island
- [ ] Sessions started with `--dangerously-skip-permissions` pass through without a card

Batch C:
- [x] Codex through its own hooks (v0.169, docs/research/codex-hooks.md): sessions, steps,
      patches, Allow / Deny cards, finish banner; `~/.codex/hooks.json`, trusted by the user in
      Codex with /hooks; replies reshaped to the bare allow / deny Codex accepts
- [x] Live: Codex connected and trusted in the desktop app (Settings > Hooks > Trust all);
      a Codex session showed in the notch with its answer
- [x] Codex trust status, read only: Chirkut recomputes Codex's hook hash and reads
      `hooks.state` in config.toml; the row says "trust the hooks in Codex" until then, with
      Open Codex and the steps; one notch reminder, then "Codex connected"
- [x] Usage meters survive a restart (kept until their window resets, age shown when stale)
- [ ] Live check: approve a Codex command from the notch
- [x] Codex's own prompt waits while Chirkut's hook runs: the hook now carries a status message
      saying to answer in the notch (needs Update + one re-trust in Codex)
- [ ] Codex app-server (terminal `codex` only; the desktop app runs a private server): parallel
      approvals, questions, replies, interrupt, compact, usage. Decide after a terminal-Codex need
- [ ] Gemini CLI, Antigravity, Copilot CLI, OpenCode through the same `--agent` tag
- [x] "Allow all", two steps: "Review N safe requests" lists exactly what would run (frozen
      when opened), "Allow N" sends it; risky (RiskClassifier), long, questions and plans stay
      for one-by-one review; every use logged (count and tools public, commands private)
- [x] Stop (one Escape, iTerm and tmux; Terminal.app's scripting cannot send a lone key) on
      working rows; Compact (`/compact`, second press confirms) on idle or finished rows
- [ ] Live check: Stop in iTerm or tmux, Compact in Terminal/iTerm (first use asks for Automation)
- [x] Subagent lines under their session: type and latest step (SubagentStart / SubagentStop)
- [ ] Group sessions by project or agent
- [x] New session from the notch: agent, recent project or Choose folder, optional worktree
      (each agent's own `--worktree`, always named for Claude), first prompt; opens iTerm or
      Terminal with the exact command typed in
- [ ] Live check: start Claude and Codex sessions, with and without a worktree
- [ ] Pre-allow safe commands from the project's package.json / Cargo.toml
- [ ] Drop a file on a session (paste its path into that terminal; needs Accessibility)
- [ ] Remote sessions over SSH (socket path override + `ssh -R`)
- [x] Weekly recap: hours, sessions, prompts, lines, approvals; a card to copy as an image; a banner on
      the first prompt of a new week. Numbers only, on this Mac
- [x] Onboarding: "Get started" pane opens on first launch (agents detected, Connect, Codex trust
      status, Calendar, a note on Music's Automation prompt) and "Show me" puts a pretend approval
      card in the island whose buttons only explain
- [ ] Onboarding: fold in the reference research (permission order, launch at login)
- [ ] Later: session memory and search (`claude --resume` list first), background repo agents

## Phase 1C: Island v2, everything in the notch (set 2026-12-02)

Spec: docs/ISLAND-V2.md. No separate windows: hovering opens one island with tabs.

- [x] Tab bar: Agents, Chat, Music, Calendar, Settings; last tab remembered
- [x] Chat and Settings moved into the island; their windows removed, menu items open the tab
- [x] Island stays open while it holds the keyboard or was opened from the menu
- [x] An alert switches to the Agents tab when it peeks
- [x] Step checklist (last 8 steps of the turn) under the working session
- [x] Music tab with progress and times; resting wing shows the app icon and state dot
- [x] Question cards size to their content (long questions no longer hide the chips)
- [x] A question arriving as a permission request reads "Waiting for your answer"
- [x] Calendar tab on EventKit, read only: today and the week strip, next 7 days grouped by day,
      "in 12 min" / "Now" labels, Join for Meet, Zoom, Teams, Webex and FaceTime links, declined
      events hidden; asks for access in the tab, links to Privacy Settings when denied
- [x] Meeting peek: a banner over any tab (title, "In 4 min", Calendar and Join), a sound, once
      per event, up to 2 min late after sleep; lead time in Settings > Calendar (default 5 min)
- [x] "Finished" banner: a session you were not watching shows its answer's first line with Open
      and Reply; several at once share one banner; never replaces a meeting banner
- [x] Settings window (sidebar: General, Coding agents, Assistant, On-device models, Island,
      About); the notch's Settings tab keeps only on-the-go switches and "All settings…"
- [x] Hide tabs from the Island pane; remembered across launches
- [x] Launch at login: Settings > General, through SMAppService.mainApp (macOS login items);
      shows when macOS needs approval, with a button to Login Items
- [x] Chat history: the last 100 chats on this Mac, reopened and continued from the clock in Chat
- [x] Agents layout: the asking session and its steps (ending "Waiting for you") beside the card;
      the finished session shows its ticked steps, "Done" and a Reply shortcut
- [x] Music artwork: Spotify's `artwork url` (downloaded once per track), Music's
      `data of artwork 1`; in the Music tab and the closed notch's wing
- [x] Usage meters and the New session "+" at notch level, either side of the cutout, on every
      tab; the Agents tab gets its full height
- [x] Media: refresh on `com.spotify.client.PlaybackStateChanged` / `com.apple.Music.playerInfo`,
      poll only every 15 s, progress bar moves on between readings
- [x] Get started opens by itself only on the very first launch
- [x] Hover: 0.25 s dwell to open, 0.6 s grace to close; alerts still open at once
- [x] Fullscreen apps: no hover opening and no side wings (window-list bounds, no permission);
      approvals still peek
- [x] Display picker and screens without a notch (floating glass card; NOTCH-V3 phase 6)
- [x] Keyboard only while typing (Atoll a2638a4): the front app is remembered when the island
      takes the keyboard and gets it back on Escape, Send, Start, a typed answer closing, or
      switching to a tab that does not type
- [ ] Live check: type in Chat, a reply and New session; Escape returns typing to your app
- [x] Cards close the moment their hook process exits (checked every 0.5 s with the peer pid;
      macOS reports POLLHUP for a half-closed Unix socket, so the socket cannot tell)
- [ ] Live check: answer a card in VS Code; the notch card closes within a second
- [x] Usage without a terminal: `claude --print` stream-json `initialize` + `get_usage` (no
      prompt, no tokens; hooks, tools, MCP and saved settings off) every 5 min when the gauges are
      older than 4 min; verified live on 2.1.334

## Phase 1D: more agents, speed and testers (set 2026-12-04)

- [x] Kiro: PermissionRequest approvals in the notch, session start and finish (#2)
- [x] Cursor's own agent: sessions, steps, finished banner; approvals stay in Cursor (#2)
- [x] `chirkut-hook --agent` translators (AgentWire); `chirkut-cli hooks --agent` for every agent
- [x] CPU at rest: still level meter by default, system spinner, slower hidden sampling,
      compiled AppleScript, 60 s media poll (12-14% to about 9% with music; near zero without) (#1)
- [x] Testers' DMG: Read Me First, quarantine dropped from helper copies (#3), signed with a free
      Apple Development certificate so permissions survive updates
- [x] GitHub Copilot (CLI and VS Code agent): sessions, steps, finished banner; approvals stay in Copilot
- [x] Lyric toggles in the Music tab; plan usage beside the notch on Agents and Home only
- [x] Settings > About > Copy report: Mac model, screens, engine check and settings, nothing personal
- [ ] Live check: a Copilot CLI and a VS Code Copilot session in the notch
- [ ] Cursor approvals from the notch, once it can tell which commands Cursor would ask about
- [ ] Live check: a Kiro permission prompt answered from the notch
- [x] Click or drag the Music tab's bar to move the song (AppleScript, or the system record)
- [x] Level bars that follow the real sound (per-app Core Audio tap, off by default): about 2.5% CPU
      on made-up audio, against up to 10% for the animated symbol
- [x] Live: with real music, notch closed and the lyric line on, 11.6% CPU against about 10.5% without
- [x] Lyrics beside the notch (split around the cutout), or under it and stepping aside for the pointer
- [x] Lyrics fallback: wider LRCLIB searches, one retry, a saved copy for offline, plain words last.
      No second service: the free ones (LRCMux, NetEase, Lyrica) state no permission for app use;
      Musixmatch is licensed but paid
- [ ] Live check: seek in Spotify, Music and a browser tab
- [ ] Lyric line under the notch at lower CPU without changing how it looks

## Phase 2: models and the chat panel

Engines (checked 2026-12-02 on this Mac, Command Line Tools only):
- Apple Foundation Models: in the SDK, available on this M5, streamed a real reply. No download.
- llama.cpp (MIT): prebuilt `llama-bNNNN-xcframework.zip` on every release, Metal shaders
  already compiled, so it works without Xcode. Runs GGUF models.
- MLX Swift (MIT): blocked until Xcode; building it needs the `metal` compiler.
- Ollama: optional, only when the user already runs it.

- [x] 2.1 Assistant module: `ChatProvider` protocol (cumulative streaming), Apple Intelligence
      provider with readable unavailability reasons, `ChatStore` (send, stream, stop, new chat,
      switch provider), chat panel window from the bird menu (Open Chat)
- [x] 2.2 Cloud providers with the user's own keys: Keychain (this device only, never logged;
      sent only to their provider). Anthropic over raw HTTP per the claude-api reference
      (`anthropic-version: 2026-10-21`, default `claude-opus-5-5` at low effort, server-side
      refusal fallback on); OpenAI, Gemini and OpenRouter through the OpenAI chat format. Model
      lists come live from each `/models` endpoint. Settings window; provider picker in chat.
      Live check pending: a real key per provider (Gemini's OpenAI-compatible base URL is unverified)
- [x] 2.3 Model catalogue: 7 GGUF models (Qwen3.5 4B/9B, Gemma 4 E2B/E4B/12B, Gemma 4 26B A4B,
      Qwen3.6 35B A3B), all Apache-2.0, each with file size, sha256 and licence read from the
      Hugging Face API on 2026-12-02 (the popular families had changed since training data, so
      nothing is from memory). Fit: needs = size x 1.15 + 1 GB; comfortable under half the RAM,
      tight under three quarters. Recommended = largest comfortable (this M5 16 GB: Qwen3.5 9B).
      Listed in Settings with fit badges
- [x] 2.4 Downloader: Application Support/Chirkut/Models, disk-space check (size + 10%),
      pause with the resume point on disk (survives relaunch), sha256 against the catalogue
      before install (a mismatch is deleted), delete. Settings groups models into Edge /
      Standard / Large with download, pause, resume, cancel, delete. Edge tier added from the
      user's request and Hugging Face likes: Qwen3.5 0.8B and 2B, MiniCPM5 1B, SmolLM3 3B,
      Granite 4.2 3B (all Apache-2.0). Live: Qwen3.5 0.8B downloaded from Hugging Face via
      `chirkut-cli models download` (same downloader), 532,517,120 bytes in 62 s, sha256 verified
- [x] 2.5 llama.cpp runtime: `llama-server` as a separate process (a model that runs out of
      memory takes down only that process), loopback only, random port and key per start, web
      UI off, thinking off (`--reasoning off`); unloaded after 10 idle minutes, on provider
      switch and on quit, and an orphan from a crash is stopped at launch. Downloaded models
      appear in Chat's provider picker. Live: Qwen3.5 0.8B answered in ~0.1 s at 148 tok/s;
      401 without the key. Uses Homebrew's llama-server for now
- [x] 2.5b llama-server (MIT, v1.1.1 build b12977) bundled in the packaged app, pinned by sha256
      (scripts/fetch-llama.sh); DMG 4 MB to 18 MB. Live: Qwen3.5 0.8B answered through it under the
      local and the Apple Development signing, with no Homebrew files loaded
- [ ] Live check: a downloaded model in the Chat tab, here and on a tester's Mac
- [x] 2.7 Assistant with tools (docs/ASSISTANT-PLAN.md A + B): one loop for Claude, OpenAI,
      Gemini, OpenRouter and downloaded models (25-step cap, 20 s per tool, 20 KB output, strict
      argument checks, orphan repair, history echoed unchanged); read-only tools: front app,
      front window text (Accessibility), screen text (Vision OCR, window only, image deleted),
      clipboard, Spotlight, recent files, time, calendar. Steps show in the chat reply
- [x] 2.8 Assistant actions (ASSISTANT-PLAN C), each approved on an island card first (Deny or
      2 min silence declines; the model is told to stop and ask): open app / link (web and mail
      only) / file, copy to clipboard, create a note, add a reminder, list and run Shortcuts,
      undo the last action (clipboard restored, note or reminder deleted). Never bulk-allowed
- [ ] Live check: ask the assistant in Chat to make a note, approve, then undo it
- [x] 2.6 ⌃⌥C opens Chat ready to type; again or Escape closes it and returns the keyboard
- [ ] Later, if asked for: a model per job; Ollama's models (less needed now the engine is bundled)

## Everyday notch

What people expect from any notch app, in this order (compared with Veylit 2.6, MIT, on 2026-12-29):

- [x] Quiet by itself while the screen is shared
- [x] Clipboard history: text, links and files; search, pin, paste; the assistant can look things up in it
- [x] Clipboard history: pictures, found by the words in them, and a preview beside the list
- [x] Music controls: volume, output picker, two-finger swipe to skip, two players at once
- [x] Focus timer: +5 minutes, and keep the Mac awake while it runs
- [x] Headphones: left, right and case battery, all paired devices, connect with one click
- [x] File shelf: drop files on the notch, then tell Chirkut what to do with them
- [x] Undo for a closed app or a moved file: ⌃⌥Z, a Home widget, or ask
- [x] Volume and brightness shown in the notch: a speaker or a sun left of the cutout, a bar right of it
  (watched, never swallowed: macOS still shows its own; live check with the real keys open)
- [x] The notch holds still while swiping between desktops: its window sits in a space of its own
  (Veylit's way, MIT; live check with a real swipe open)

## Phase 3: voice

From OpenNotch (MIT, reusable with attribution): one AVAudioEngine with voice processing so
speech output and barge-in share echo cancellation; a polish guard that rejects a dictation
"polish" that turned into an answer. Not its wake word (an English-only transcript match).

Candidates from the user's Hugging Face likes (2026-12-02; all need "accept terms" before
download, and none are GGUF, so they need their own runtime, e.g. ONNX Runtime):
- bharatgenai/Shrutam-HindiASR-1.0: Hindi speech-to-text, Apache-2.0
- ai4bharat/indic-conformer-600m-multilingual: Indic speech-to-text (ONNX), MIT
- ai4bharat/IndicF5: Indic text-to-speech, MIT
- ai4bharat/indic-parler-tts: Indic text-to-speech, Apache-2.0

- [x] Push-to-talk (⌃⌥V) with macOS 26's on-device speech-to-text (ASSISTANT-PLAN E)
- [x] Spoken replies to spoken questions with macOS's voices (off by default)
- [ ] Live check: ask by voice and hear the answer, in English and Hindi
- [x] Hands-free mode with a wake word ("Hey Chirkut", off by default; live check with a real voice open)

## Phase 4: Mac control

From OpenNotch (MIT): screen text through the Accessibility tree (secure fields skipped) with a
Vision OCR fallback; a clipboard-safe ⌘V paste to one process; agent-loop guards (tool budget,
repeat bounce, invalid-JSON retry, parallel read-only calls); an untrusted-content fence. Unlike
OpenNotch, network fetches after a screen read need approval, and no unauthenticated IPC.

- [ ] Accessibility actions, screen capture, OCR as assistant tools
- [ ] Deterministic confirmation gate for destructive actions

## Phase 5: Chrome extension

- [ ] Separate repo, Manifest V3
- [ ] Native Messaging host installed by Chirkut
- [ ] Page reading, clicking, form filling, tab reporting

## Phase 6: wider reach

- [ ] Codex app-server control socket; Antigravity (Gemini CLI was replaced by Antigravity CLI for
      free users in June 2026, docs/research/more-agents.md)
- [ ] Phone notifications and approvals over infrastructure we control

## Open decisions

- Licence: open source under GPL, or closed. Tracked through THIRD_PARTY.md until decided.
- Test on Apple's PROLED MacBook Pro, whose built-in Dynamic Island occupies the same pixels.
