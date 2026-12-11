# Mac task suite: first results, 2026-12-11

The suite (`Sources/Assistant/TaskSuite.swift`, run by `CHIRKUT_TASK_SUITE`, see `Sources/Chirkut/TaskSuiteRunner.swift`) ran
14 real tasks 5 times each on a MacBook Pro, Apple M5, 16 GB, macOS 27.3, with the Bhidu personality on. A task counts only
when every run passed (pass^5). Characters sent are about four to a token. No cloud model was run.

## apple-intelligence

Done in every run: 13 of 14 tasks. Runs passed: 69 of 70.

| Task | Passed | Steps | Seconds | Characters sent | First failure |
|---|---|---|---|---|---|
| time | 5/5 | 0.0 | 1.2 | 2023 |  |
| battery | 5/5 | 1.0 | 1.2 | 2086 |  |
| percent | 5/5 | 1.0 | 1.4 | 2224 |  |
| front-app | 4/5 | 0.8 | 1.4 | 2130 | called("front_app", argsContain: []) |
| calendar | 5/5 | 1.0 | 1.3 | 2246 |  |
| shortcuts | 5/5 | 1.0 | 1.2 | 2145 |  |
| clipboard-read | 5/5 | 1.0 | 1.3 | 2120 |  |
| clipboard-write | 5/5 | 1.2 | 1.3 | 2134 |  |
| find-file | 5/5 | 1.8 | 3.4 | 2613 |  |
| note | 5/5 | 1.0 | 2.4 | 2094 |  |
| reminder | 5/5 | 1.0 | 12.0 | 2205 |  |
| open-app | 5/5 | 1.0 | 1.7 | 2126 |  |
| ax-click | 5/5 | 1.0 | 1.7 | 2745 |  |
| small-talk | 5/5 | 0.0 | 1.3 | 1941 |  |



## local-gemma-4-e4b-q4

Done in every run: 5 of 14 tasks. Runs passed: 39 of 70.

| Task | Passed | Steps | Seconds | Characters sent | First failure |
|---|---|---|---|---|---|
| time | 0/5 | 0.8 | 2.4 | 5956 | answerHour |
| battery | 5/5 | 1.0 | 1.6 | 6651 |  |
| percent | 1/5 | 1.0 | 2.1 | 6845 | answerNumber(397.8, within: 0.05) |
| front-app | 0/5 | 0.0 | 1.4 | 3545 | called("front_app", argsContain: []) |
| calendar | 5/5 | 1.0 | 1.6 | 6759 |  |
| shortcuts | 0/5 | 0.0 | 1.4 | 2997 | called("list_shortcuts", argsContain: []) |
| clipboard-read | 2/5 | 0.4 | 1.7 | 4697 | called("read_clipboard", argsContain: []) |
| clipboard-write | 5/5 | 1.0 | 1.4 | 6756 |  |
| find-file | 4/5 | 0.8 | 3.1 | 6618 | called("spotlight_search", argsContain: []) |
| note | 5/5 | 1.0 | 2.7 | 6793 |  |
| reminder | 0/5 | 0.0 | 1.4 | 3345 | called("create_reminder", argsContain: ["plumber"]) |
| open-app | 4/5 | 0.8 | 1.4 | 6124 | appRunning(bundleID: "com.apple.calculator") |
| ax-click | 3/5 | 0.0 | 1.6 | 5333 | windowText(bundleID: "com.apple.calculator", contains: "7") |
| small-talk | 5/5 | 0.0 | 1.3 | 2993 |  |



## What the runs showed

- Apple Intelligence: 13 of 14 tasks in every run. Once in five it answered "which app am I using" without calling `front_app`.
- Gemma 4 E4B: 5 of 14. Two causes, both in the harness, not the model's ability to call tools:
  - For models this size Chirkut asks `Mind` what a request needs first, and it judged "which app am I using", "which
    shortcuts do I have", "remind me to call the suite plumber" and "what did I copy just now" as needing no tool, so none
    was offered and the model said it could not see the screen or asked what was meant.
  - It answered English questions in Hindi (Devanagari), with numbers in words ("तीन सौ सत्तानबे दशमलव आठ"). The answers were
    right, but the time and percent checks cannot read numbers in words, so those two rows understate it.
- The first run, before this PR's fixes: `calculate` rejected "17% of 2340" and Apple's model then guessed 408; Spotlight
  missed `chirkut-suite-invoice-march.txt` when asked for "chirkut suite invoice". Both tools are fixed here.
- Adding a reminder takes about 12 s through AppleScript (P1: EventKit).
- Everything the runs created was undone; the clipboard was put back and the suite's folder removed.

## After the fixes in the next PR (same day, Gemma 4 E4B)

Done in every run: 11 of 14 tasks (was 5). Runs passed: 64 of 70 (was 39). The cause was mostly one regression: the retry
wrapper (#20) hid `mustCall` from the local backend, so Gemma was no longer told to call a tool for "what did I copy" or
"which app am I using". Also fixed: `front_app` belongs to the screen need, Shortcuts are reachable through "open", and a
reminder or a note must be made, not promised. What stays: the Chill and OG personalities answer in Hindi by design, so
the time check cannot read "पाँच बजकर छियालीस मिनट"; once a user copied something mid-run, which the suite now leaves alone.
