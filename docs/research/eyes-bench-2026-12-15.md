# Eyes bench: first results, 2026-12-15

Run inside the app (`CHIRKUT_EYES_BENCH`, `Sources/Chirkut/EyesBench.swift`) on a MacBook Pro, Apple M5, 16 GB, against
Suite Desk's Note tab. Two runs a few minutes apart; Chirkut was relaunched between them. The window sat partly off the left
edge of the screen (x −81 in run 2), which the positions handle.

## Capture

| Run | Path | Tries | Failed | First ms | p50 ms | p95 ms |
|---|---|---|---|---|---|---|
| 1 | ScreenCaptureKit | 100 | 0 | 99 | 15 | 18 |
| 1 | `screencapture -l` | 20 | 1 ("could not capture the window") | 60 | 45 | 128 |
| 2 | ScreenCaptureKit | 100 | 0 | 42 | 17 | 18 |
| 2 | `screencapture -l` | 20 | 0 | 51 | 47 | 52 |

Captures were 1280x904 pixels for a 640x452 pt window (Retina, 2x).

## Text recognition (Vision)

| Run | Level | First call ms | Warm p50 ms | Warm p95 ms | Note lines read |
|---|---|---|---|---|---|
| 1 | fast | 119 | 6 | 7 | 3 of 3 |
| 1 | accurate | 25,340 | 52 | 62 | 3 of 3 |
| 2 | fast | 28 | 6 | 8 | 3 of 3 |
| 2 | accurate | 88 | 46 | 57 | 3 of 3 |

The accurate recogniser's first call took 25.3 s in run 1 and 88 ms in run 2: the model stayed loaded by the system
between the two launches, so the long first call happens only when it has been dropped (after a restart or memory pressure).

App memory rose from 115 MB to 241 MB (run 1) and 117 MB to 253 MB (run 2) once both recognisers had run.

Positions: "buy milk" was found at x −49, y 233, 46x12 pt, 32 pt inside the window's left edge, matching the note's inset.

## What it decided

- `read_screen_text` captures in the app through ScreenCaptureKit: 0 failures in 200, about 16 ms typical, against
  `screencapture` at 1 failure in 40 and about 46 ms. The 90 s hang seen from a command-line probe
  (`docs/research/mac-assistant-harness-and-control.md`) did not happen in the app; a 3 s deadline with the old path as
  fallback stays anyway.
- Accurate OCR stays for reading to the user: about 50 ms warm, under Phase 1's 200 ms target. Because its first call can
  take 25 s, both recognisers are loaded once per launch when a spoken conversation starts, not at launch (about 126 MB).
- Fast OCR (6 ms warm) read the note as well here; it is the one for the agent's loop once frames stream (next slice).
