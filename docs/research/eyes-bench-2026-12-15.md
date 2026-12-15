# Eyes bench: first results, 2026-12-15

Run inside the app (`CHIRKUT_EYES_BENCH`, `Sources/Chirkut/EyesBench.swift`) on a MacBook Pro, Apple M5, 16 GB, against Suite Desk's Note tab. The window sat partly off the left edge of the screen in this run (x -81).

| Capture | Tries | Failed | First ms | p50 ms | p95 ms | Pixels |
|---|---|---|---|---|---|---|
| screenCaptureKit | 100 | 0 | 42 | 17 | 18 | 1280x904 |
| screencapture | 20 | 0 | 51 | 47 | 52 |  |

| OCR | Cold ms | Warm p50 ms | Warm p95 ms | Lines | Read the note |
|---|---|---|---|---|---|
| fast | 28 | 6 | 8 | 11 | 3 of 3 |
| accurate | 88 | 46 | 57 | 11 | 3 of 3 |

"buy milk" found at x -49, y 233, 46x12 pt (global top-left).
Window frame used: (-81.0, 134.0, 642.0, 454.0). Capture frame: (-81.0, 134.0, 642.0, 454.0).

App memory: 117 MB before OCR, 253 MB after both recognisers ran.


## What it decided

- `read_screen_text` captures in the app through ScreenCaptureKit: 0 failures in 100, 15 ms typical, against `screencapture` at 1 failure in 20 and 45 ms. The 90 s hang seen from a command-line probe did not happen in the app; a 3 s deadline with the old path as fallback stays anyway.
- Accurate OCR stays for reading to the user: 52 ms warm, under the 200 ms Phase 1 target. Its first call took 25.3 s, so both recognisers are loaded when a conversation starts (spoken), once per launch, not at launch: together they add about 126 MB.
- Fast OCR (6 ms warm) read the note as well here; it is the one for the agent's loop once frames stream (next slice).
