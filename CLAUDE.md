# CLAUDE.md

Guidance for Claude Code in this repository.

## What this is

**Chirkut** is a native macOS notch companion (Swift, SwiftUI + AppKit, menu-bar app, macOS 26+,
Apple Silicon). It is a real product, owned by Aman, private repo `aman-tripathii/chirkut`.
Read [docs/PRODUCT.md](docs/PRODUCT.md) for the features and [docs/ROADMAP.md](docs/ROADMAP.md)
for what is being built now.

## Commands

```
swift build           compile (works with Command Line Tools; Xcode not required)
scripts/test.sh       all Swift Testing suites (retries only the TestingMacros plugin flake)
swift run Chirkut     launch the app
```

## Non-negotiable rules

1. **Record every borrowed line.** We write code ourselves first. When we copy or adapt code from
   another project, the file gets this header, and a row goes in [THIRD_PARTY.md](THIRD_PARTY.md):

   ```swift
   // Adapted from <owner>/<repo> @ <commit>, <path>, licence <SPDX>.
   ```

   Why: the licence decision for Chirkut is still open. Code from **GPL** projects (boring.notch,
   Atoll, OpenBar, DynamicNotch, NotchBar) obliges Chirkut to ship under GPL with source once it
   is distributed. MIT, BSD and Apache code (coucou, claude-hud, DynamicNotchKit,
   mediaremote-adapter) only needs its notice kept. The ledger keeps that choice reversible: going
   closed-source later means rewriting the GPL rows, not auditing the whole tree.

2. **The hook channel is a security boundary.** Whoever writes to the hook socket can approve an
   agent's tool calls. The socket lives in a 0700 per-user directory (never `/tmp`), is mode 0600,
   and every connection's peer uid is checked with `getpeereid`. See
   [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#hook-channel).

3. **Hooks fail open to the agent's own prompt.** If Chirkut is not running, crashes or times out,
   the hook exits 0 with no decision and the agent shows its normal dialog. Chirkut must never
   block, approve or deny anything it did not show the user.

4. **Never touch another app's credentials.** Usage and limits come from documented surfaces only:
   Claude Code's statusLine `rate_limits` field and the transcript files. Never read, refresh or
   write an agent's OAuth tokens or Keychain items.

5. **Settings edits are surgical.** When installing hooks into `~/.claude/settings.json` (or any
   agent's config): parse it, refuse to write if it does not parse, back it up with a timestamp,
   add only our entries tagged with a marker, write atomically, and support exact uninstall.

6. **Destructive assistant actions need a yes.** Sending, deleting, paying, posting and running
   shell commands from the assistant go through a deterministic confirmation gate that no model
   can bypass.

7. **Keys stay in the Keychain and out of logs.** API keys are stored in the Keychain and redacted
   from every log line. Nothing the user says or types leaves the Mac unless they picked a cloud
   provider for that job.

8. **Private Apple APIs sit behind a fallback.** MediaRemote, SkyLight and CGS calls break across
   macOS releases. Every use is isolated in one type with a public-API fallback or a clean
   "unavailable" state.

## Conventions

- One SwiftPM target per feature area; the compiler enforces boundaries. Add a target when its
  phase starts.
- Pure logic (geometry, protocol, parsing) has no AppKit import and is unit-tested.
- `@MainActor` for UI and window code. Swift 6 strict concurrency, no `@unchecked Sendable`
  without a comment explaining why.
- Accessibility identifiers on every interactive view: stable, kebab-case.
- Tests use Swift Testing (`import Testing`).
- **No SwiftUI macros while building with the Command Line Tools**: `@State`, `@Entry`,
  `@Previewable`, `#Preview` fail ("plugin for module 'SwiftUIMacros' not found"). The CLT ship
  only the Observation, Swift and Testing macro plugins. Use `@Observable` models and
  `TimelineView` instead. Lift this once Xcode is the build tool.
- "plugin for module 'TestingMacros' not found" on every file of one test target means a test in
  that target crashed the macro plugin server, not a missing plugin. Known trigger: a
  two-parameter `@Test` fed `arguments:` of tuples; pass one tuple parameter instead. Move new
  test files aside to find the culprit. Inline nested-array literals in `arguments:` and a
  `#require` nested inside `#expect` are suspects too. If it persists with no code change, the
  build cache is corrupt: `rm -rf .build` (regenerated) fixes it.
- Also seen crashing it: a mixed-type dictionary literal (`["a": true, "b": "x"]`, inferred as
  `[String: Any]`) passed straight into a call inside `#expect`. Bind it to a typed `let` first.
- Keep one `@Suite` per test file. A file with four suites failed every time with the
  TestingMacros error while each suite compiled alone; splitting it fixed it.
- Also seen crashing it: a `@Suite` with a trait (`.serialized`) together with an `init()`. Set
  shared state in a helper called from each test instead.
- In `#expect`, compare `CGFloat` against `CGFloat(...)`, not a bare integer sum: the sum was
  typed `Int` and `238.0 == 238` evaluated to false.

## Reference projects

[docs/REFERENCES.md](docs/REFERENCES.md) lists every reference link the owner shared, with licences and what to look at; check it when stuck.
[docs/research/notch-landscape.md](docs/research/notch-landscape.md) maps which project to look at
for each problem, with its licence. Look there when stuck.
