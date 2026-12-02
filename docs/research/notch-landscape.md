# Notch landscape: where to look when stuck

Source-level review done 2026-12-02 against each repo's default branch. Re-check before relying on
a detail; these projects move fast.

## Licence quick reference

| Project | Licence | Copy code? |
|---|---|---|
| Louis-CFM/coucou | MIT (name, mascot, icons, sounds reserved) | Yes, keep the notice |
| nsozturk/claude-hud | MIT | Yes, keep the notice |
| yuuichieguchi/claude-remote-approver | MIT | Yes, keep the notice |
| DynamicNotchKit, NotchDrop, Calendr | MIT | Yes, keep the notice |
| ungive/mediaremote-adapter | BSD-3 | Yes, keep the notice |
| TheBoredTeam/boring.notch | GPL-3.0 | Only if Chirkut ships GPL |
| Ebullioscopic/Atoll | GPL-3.0 | Only if Chirkut ships GPL |
| wrr-studio/OpenBar | GPL-3.0-or-later | Only if Chirkut ships GPL |
| jackson-storm/DynamicNotch | GPL-3.0 | Only if Chirkut ships GPL |
| srisanthosh/NotchBar | GPL-3.0 | Only if Chirkut ships GPL |

## Problem → where to look

| Problem | Best reference | Notes |
|---|---|---|
| Notch geometry, panel setup | boring.notch `sizing/matters.swift`, `BoringNotchWindow.swift` | Width from the auxiliary strips, height from the safe-area inset |
| Island above full-screen apps | boring.notch `BoringNotchSkyLightWindow.swift`, DynamicNotch `SkyLightOperator.swift` | Private SkyLight; keep behind a fallback |
| Widget priority model | DynamicNotch `NotchContentProtocol.swift`, `NotchContentPriority.swift` | Each content type declares priority, stack, compact and expanded views |
| Claude Code hook server | OpenBar `ClaudeHookServer.swift`, `ClaudeHookInstaller.swift` | `nc -U` hook with trailing `exit 0`, 0600 socket, `getpeereid`, timestamped backup, marker comment |
| Hook server (MIT) | coucou `HookServer.swift` | 0700 dir, 0600 socket, `getpeereid`; hooks need python3 |
| Answering questions and permissions | claude-hud `bin/claude-hud-hook`, `ClaudeSessionWatcher.swift` | `updatedInput` for AskUserQuestion, `updatedPermissions` for always-allow. Do NOT copy its 0777 `/tmp` socket |
| Session state without sockets | NotchBar `Features/Claude/` | Per-session marker files from four hooks, FSEvents watcher |
| Plan usage without tokens | coucou `ClaudePlanGauge.swift`, NotchBar `statusline.sh` | statusLine `rate_limits` field |
| Cost from transcripts | Atoll `JSONLUsageParser.swift`, NotchBar `TranscriptScanner.swift` | Incremental read by byte offset |
| Codex | OpenBar `CodexSessionClient.swift` | Codex app-server control socket |
| Now playing on macOS 15.4+ | mediaremote-adapter (upstream) | Perl subprocess workaround; boring.notch and Atoll both use it |
| Phone sync | coucou `SessionPublisher.swift` | Private CloudKit with encrypted fields, stateless APNs relay |
| Extension SDK / plugin seam | Atoll `services/Extensions/ExtensionRPCServer.swift` | Loopback JSON-RPC plus XPC |

## Things not to copy

- Atoll refreshes Claude Code's OAuth token and writes it back to the Keychain
  (`ClaudeQuotaClient.swift`, `KeychainReader.swift`). Its own comments admit Claude Code can lose
  its refresh token. CLAUDE.md rule 4 forbids this.
- DynamicNotch's "Face ID" stores the login password and types it after face *detection*, with no
  identity match. Any face unlocks the Mac.
- claude-hud's 0777 socket in `/tmp`: any local process can bind it first and approve everything.
- claude-remote-approver's public ntfy.sh topic: anyone holding the topic name can approve, and
  commands and paths sit in a third-party cache.
- OpenBar's default-on telemetry ping.

## Market notes

- Paid: NotchNook Pro ($19 or $3/month, has AI agent approvals), Droppy ($9.99), Alcove ($12.99),
  Notchy ($24.99). Free: Vorssaint (GPL, 32k stars), boring.notch, Atoll, coucou.
- Apple shipped its own Dynamic Island on the PROLED MacBook Pro (November 2026). It occupies the
  pixels every notch app draws in; behaviour next to it is untested.
