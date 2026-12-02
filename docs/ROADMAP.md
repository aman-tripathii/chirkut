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
- [ ] 1.13d Settle the bundle id (now `app.chirkut.Chirkut`) and replace the placeholder icon
      before the first public release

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
- [ ] 2.5 llama.cpp runtime in an XPC service (a model that runs out of memory never takes the
      island down)
- [ ] 2.6 Per-job routing (chat, voice later); Ollama when present; island button and global
      hotkey to open chat

## Phase 3: voice

Candidates from the user's Hugging Face likes (2026-12-02; all need "accept terms" before
download, and none are GGUF, so they need their own runtime, e.g. ONNX Runtime):
- bharatgenai/Shrutam-HindiASR-1.0: Hindi speech-to-text, Apache-2.0
- ai4bharat/indic-conformer-600m-multilingual: Indic speech-to-text (ONNX), MIT
- ai4bharat/IndicF5: Indic text-to-speech, MIT
- ai4bharat/indic-parler-tts: Indic text-to-speech, Apache-2.0

- [ ] Push-to-talk: WhisperKit speech-to-text, on-device text-to-speech
- [ ] Hands-free mode with a wake word

## Phase 4: Mac control

- [ ] Accessibility actions, screen capture, OCR as assistant tools
- [ ] Deterministic confirmation gate for destructive actions

## Phase 5: Chrome extension

- [ ] Separate repo, Manifest V3
- [ ] Native Messaging host installed by Chirkut
- [ ] Page reading, clicking, form filling, tab reporting

## Phase 6: wider reach

- [ ] Codex (app-server control socket), Gemini CLI, Antigravity adapters
- [ ] Phone notifications and approvals over infrastructure we control

## Open decisions

- Licence: open source under GPL, or closed. Tracked through THIRD_PARTY.md until decided.
- Test on Apple's PROLED MacBook Pro, whose built-in Dynamic Island occupies the same pixels.
