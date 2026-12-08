# References

Projects the owner pointed to as references (2026-12-02). Look here first when stuck: how they
solved it, and what their commit history says went wrong.

Rules: CLAUDE.md rule 1. Write it ourselves first. Copying or adapting is allowed from any of
these, GPL included, but every borrowed file gets the provenance header and a THIRD_PARTY.md row:
GPL code obliges Chirkut to ship under GPL with source once distributed, and the ledger keeps that
choice reversible. Never use NotchNook or Droppy assets.
Licences below come from each LICENSE file where marked, otherwise CLAUDE.md's record; "unchecked" means nobody has read the LICENSE yet.

## Coding agents in the notch

| Project | Look at it for | Licence |
|---|---|---|
| [Louis-CFM/coucou](https://github.com/Louis-CFM/coucou) | Phase 1 parity target: features, UI, behaviour for coding agents | MIT code (LICENSE read); name, character and artwork reserved (LICENSE-ASSETS.md) |
| [wrr-studio/OpenBar](https://github.com/wrr-studio/OpenBar) | Agent bar ideas, question answering | GPL-3.0 (LICENSE read) |
| [yuuichieguchi/claude-remote-approver](https://github.com/yuuichieguchi/claude-remote-approver) | Remote approval flow for Claude Code | MIT (LICENSE read) |
| [nsozturk/claude-hud](https://github.com/nsozturk/claude-hud) | Usage and status display | MIT (LICENSE read) |
| [srisanthosh/NotchBar](https://github.com/srisanthosh/NotchBar) | Notch bar for agents | GPL-3.0 (LICENSE read) |

## Notch shells and modules

| Project | Look at it for | Licence |
|---|---|---|
| [TheBoredTeam/boring.notch](https://github.com/TheBoredTeam/boring.notch) | Notch panel, music, hover behaviour | GPL-3.0 (LICENSE read 2026-12-02) |
| [Ebullioscopic/Atoll](https://github.com/Ebullioscopic/Atoll) | Dynamic-island style modules | GPL-3.0, a boring.notch fork (LICENSE read) |
| [jackson-storm/dynamicnotch](https://github.com/jackson-storm/dynamicnotch) | Notch animations and layout | GPL-3.0 (LICENSE read) |
| [Laxman824/OpenNotch](https://github.com/Laxman824/OpenNotch) | Voice, Mac control (AX + OCR) for Phases 3 and 4 | MIT (LICENSE read) |
| [mediar-ai/fazm](https://github.com/mediar-ai/fazm) | Mac control and assistant ideas | No LICENSE file (README says MIT): treat as unlicensed, ideas only |
| [bolna-ai/bolna](https://github.com/bolna-ai/bolna) | How a voice agent is wired: listening, model, voice and interruptions over one stream. Built for phone calls on cloud services, in Python, so nothing runs on the Mac | MIT (per GitHub, read 2026-12-08): ideas, and code with a provenance header |

## The assistant and Mac agent (Phases 2 to 4; owner's pick 2026-12-02, Mirai first)

| Source | Look at it for | Licence |
|---|---|---|
| [trymirai.com](https://trymirai.com/), [overview](https://trymirai.com/overview) | The model to follow: on-device Mac assistant, product and UX | product site |
| [CellCog: Mirai on-device Mac assistant](https://cellcog.ai/blog/mirai-on-device-mac-assistant/) | Write-up of how Mirai works | article |
| [vercel-labs/agent-desktop](https://github.com/vercel-labs/agent-desktop) | Accessibility control done rigorously: snapshot refs, action ladder, timeouts (Rust) | Apache-2.0 (LICENSE read) |
| [FlayrLabs/max](https://github.com/FlayrLabs/max) | Closest stack to Chirkut (Swift 6, CLT, macOS 26): agent loop, screen tools | MIT (LICENSE read) |
| [mediar-ai/fazm](https://github.com/mediar-ai/fazm) | Mac control and assistant (also listed below) | No LICENSE file: ideas only |
| [Louis-CFM/coucou](https://github.com/Louis-CFM/coucou) | Agent UX (also listed above) | MIT code |


## Design and product (reference only, no assets)

| Source | Look at it for |
|---|---|
| [Leonxlnx/taste-skill](https://github.com/Leonxlnx/taste-skill) | Design rules adapted in docs/DESIGN.md (MIT) |
| [getnotchnook.com](https://getnotchnook.com/?lang=en) | Tab bar, agent checklist beside the card, reply after Done |
| [getdroppy.app](https://getdroppy.app/), [features](https://getdroppy.app/features), [blog: best dynamic island apps](https://getdroppy.app/blog/best-dynamic-island-apps-mac) | Modular surfaces, "Claude finished" banner, landscape |

## Agent sources (wire formats)

| Source | Notes |
|---|---|
| Claude Code hooks | docs/research/claude-code-hooks.md (verified against the binary) |
| [openai/codex](https://github.com/openai/codex) tag `rust-v0.169.0` | docs/research/codex-hooks.md (verified from source) |

## Other

| Source | Notes |
|---|---|
| [supertone-inc/supertonic](https://github.com/supertone-inc/supertonic) | Open on-device TTS named in that README; a candidate to evaluate for Phase 3 voice |

Research notes: docs/research/mirai-findings.md and docs/research/mac-agent-findings.md
(assistant), docs/research/notch-references-findings.md (notch shells) and
docs/research/agent-references-findings.md (coding agents). OpenBar's docs/terminal-hosts.md and
docs/codex-sessions.md are the closest prior art to Chirkut.
