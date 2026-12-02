# References

Projects the owner pointed to as references (2026-12-02). Look here first when stuck: how they
solved it, and what their commit history says went wrong.

Rules (CLAUDE.md): ideas from any of them; code only from permissive licences (MIT / Apache-2.0 /
BSD), with a provenance header and an entry in THIRD_PARTY.md; never copy GPL or AGPL code; never
use NotchNook or Droppy assets.
Licences are read from each repo's LICENSE file; "unchecked" means not read yet.

## Coding agents in the notch

| Project | Look at it for | Licence |
|---|---|---|
| [Louis-CFM/coucou](https://github.com/Louis-CFM/coucou) | Phase 1 parity target: features, UI, behaviour for coding agents | unchecked |
| [wrr-studio/OpenBar](https://github.com/wrr-studio/OpenBar) | Agent bar ideas, question answering | unchecked |
| [yuuichieguchi/claude-remote-approver](https://github.com/yuuichieguchi/claude-remote-approver) | Remote approval flow for Claude Code | unchecked |
| [nsozturk/claude-hud](https://github.com/nsozturk/claude-hud) | Usage and status display | unchecked |
| [srisanthosh/NotchBar](https://github.com/srisanthosh/NotchBar) | Notch bar for agents | unchecked |

## Notch shells and modules

| Project | Look at it for | Licence |
|---|---|---|
| [TheBoredTeam/boring.notch](https://github.com/TheBoredTeam/boring.notch) | Notch panel, music, hover behaviour | unchecked |
| [Ebullioscopic/Atoll](https://github.com/Ebullioscopic/Atoll) | Dynamic-island style modules | unchecked |
| [jackson-storm/dynamicnotch](https://github.com/jackson-storm/dynamicnotch) | Notch animations and layout | unchecked |
| [Laxman824/OpenNotch](https://github.com/Laxman824/OpenNotch) | Voice, Mac control (AX + OCR) for Phases 3 and 4 | unchecked |
| [mediar-ai/fazm](https://github.com/mediar-ai/fazm) | Mac control and assistant ideas | unchecked |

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
