# Mac task suite: Phase 0 baseline, 2026-12-15

The suite now has 23 tasks: the 15 single-step tasks and the 8 multi-step tasks in Suite Desk (`Sources/suite-desk`).
One run per task and brain on a MacBook Pro, Apple M5, 16 GB, with the Bhidu personality on. No cloud model was run.
With one run, "done in every run" means "done once": rerun with `CHIRKUT_TASK_RUNS=5` before comparing small differences.

## What the multi-step failures were

| Cause | Tasks | Fix, and when |
|---|---|---|
| The UI tools were never offered. `ToolPicker` adds `ui_snapshot` only on words like click, press, type, fill, menu, tick. "Rename", "change", "edit", "turn off", "field" and "tab" are missing, so the model answered "I cannot" without trying | desk-rename, desk-note, desk-settings (all three brains) | Fixed in the next PR: editing verbs, and change verbs when the request names an app |
| Stale refs after a tab switch. Apple's model clicked the Sign-up tab, then typed into refs from the snapshot taken before it. The tool says "take a new ui_snapshot", and the model did not | desk-form (Apple) | Phase 5 (re-read state after each action); a cheaper guard is to refuse refs from a snapshot older than the last click |
| No pointer and no menu-bar walk. Two models claimed the target was "disabled" instead of saying they could not reach it | desk-canvas, desk-menu | Phase 2 (pointer tools, menu-bar walk) |
| The UI tools were offered, and the model still said it could not reach Suite Desk or Calculator (Apple, Gemma) | desk-two-app | Tool tuning (`training/`) |
| The 1.7B model wandered: Mail.app and mailto for a Suite Desk draft, 16 steps and 156,514 characters on the Calculator task | LFM3 desk-mail, desk-two-app | Tool tuning (`training/`) |
| The check wants Devanagari for "kya haal hai, sab theek?", which is written in Latin letters. Apple answered in Latin Hinglish, arguably right | hindi-talk (Apple, LFM3) | Decide whether a Latin-script request should get a Latin-script answer, then fix the check or the prompt |

Gemma 4 E4B also leaked a stage direction, "(साँस)" ("breath"), at the start of two answers.

Gemma 4 E4B went from 5 of 14 single-step tasks on 2026-12-11 to all 15 now. The tool-loop and leaked-call fixes of PR #46 are among
the changes since then. Its first-call p95 of 10.5 s is the model loading on the first task.


## apple-intelligence

Done in every run: 15 of 23 tasks. Runs passed: 15 of 23.

Time per run: p50 1.6 s, p95 6.2 s. Time to the first tool call: p50 0.9 s, p95 1.3 s.
Peak memory: Chirkut 105 MB.

| Task | Passed | Steps | Seconds | Characters sent | First failure |
|---|---|---|---|---|---|
| time | 1/1 | 0.0 | 4.2 | 2100 |  |
| battery | 1/1 | 1.0 | 1.3 | 2168 |  |
| percent | 1/1 | 1.0 | 1.5 | 2301 |  |
| front-app | 1/1 | 1.0 | 1.4 | 2224 |  |
| calendar | 1/1 | 1.0 | 1.4 | 2323 |  |
| shortcuts | 1/1 | 1.0 | 1.3 | 2222 |  |
| clipboard-read | 1/1 | 1.0 | 1.4 | 2197 |  |
| clipboard-write | 1/1 | 1.0 | 1.4 | 2210 |  |
| find-file | 1/1 | 2.0 | 4.2 | 2361 |  |
| note | 1/1 | 1.0 | 3.3 | 2171 |  |
| reminder | 1/1 | 1.0 | 2.3 | 2170 |  |
| open-app | 1/1 | 1.0 | 1.6 | 2203 |  |
| ax-click | 1/1 | 1.0 | 2.3 | 2822 |  |
| small-talk | 1/1 | 0.0 | 1.5 | 2018 |  |
| hindi-talk | 0/1 | 0.0 | 1.4 | 2020 | answerInHindi(true) |
| desk-mail | 1/1 | 6.0 | 6.7 | 4366 |  |
| desk-rename | 0/1 | 0.0 | 1.6 | 3066 | desk("files", is: "report-final.txt, budget.xlsx, photo.png") |
| desk-note | 0/1 | 0.0 | 1.0 | 2168 | desk("note", is: "Groceries\nbuy oat milk\ncall the plumber") |
| desk-form | 0/1 | 5.0 | 6.2 | 3684 | desk("signup.name", is: "Asha Rao") |
| desk-canvas | 0/1 | 2.0 | 3.0 | 3898 | desk("canvasHit", is: "red") |
| desk-menu | 0/1 | 2.0 | 3.1 | 3357 | desk("archived", is: "true") |
| desk-two-app | 0/1 | 0.0 | 1.7 | 3329 | windowNumber(bundleID: "com.apple.calculator", 6170.0) |
| desk-settings | 0/1 | 0.0 | 1.1 | 2041 | desk("autoSync", is: "false") |

## local-lfm3-1.7b-q4

Done in every run: 14 of 23 tasks. Runs passed: 14 of 23.

Time per run: p50 1.2 s, p95 8.4 s. Time to the first tool call: p50 0.5 s, p95 1.1 s.
Peak memory: Chirkut 124 MB, model server 1412 MB.

| Task | Passed | Steps | Seconds | Characters sent | First failure |
|---|---|---|---|---|---|
| time | 1/1 | 1.0 | 8.4 | 4453 |  |
| battery | 1/1 | 1.0 | 0.9 | 4501 |  |
| percent | 1/1 | 1.0 | 1.1 | 5141 |  |
| front-app | 1/1 | 1.0 | 1.2 | 4563 |  |
| calendar | 1/1 | 1.0 | 0.7 | 5045 |  |
| shortcuts | 1/1 | 1.0 | 1.6 | 4659 |  |
| clipboard-read | 1/1 | 1.0 | 0.8 | 4556 |  |
| clipboard-write | 1/1 | 1.0 | 0.7 | 4602 |  |
| find-file | 1/1 | 1.0 | 3.0 | 4971 |  |
| note | 1/1 | 1.0 | 1.4 | 4639 |  |
| reminder | 1/1 | 1.0 | 1.0 | 4614 |  |
| open-app | 1/1 | 1.0 | 0.7 | 4655 |  |
| ax-click | 1/1 | 3.0 | 1.6 | 15340 |  |
| small-talk | 1/1 | 0.0 | 0.5 | 981 |  |
| hindi-talk | 0/1 | 0.0 | 1.1 | 983 | answerInHindi(true) |
| desk-mail | 0/1 | 3.0 | 4.0 | 14244 | deskCount("drafts", 1) |
| desk-rename | 0/1 | 5.0 | 8.3 | 59412 | desk("files", is: "report-final.txt, budget.xlsx, photo.png") |
| desk-note | 0/1 | 1.0 | 1.0 | 4722 | desk("note", is: "Groceries\nbuy oat milk\ncall the plumber") |
| desk-form | 0/1 | 1.0 | 3.6 | 18869 | desk("signup.name", is: "Asha Rao") |
| desk-canvas | 0/1 | 7.0 | 116.7 | 50297 | desk("canvasHit", is: "red") |
| desk-menu | 0/1 | 1.0 | 2.6 | 14538 | desk("archived", is: "true") |
| desk-two-app | 0/1 | 16.0 | 8.2 | 156514 | windowNumber(bundleID: "com.apple.calculator", 6170.0) |
| desk-settings | 0/1 | 0.0 | 0.8 | 1004 | desk("autoSync", is: "false") |

## local-gemma-4-e4b-q4

Done in every run: 16 of 23 tasks. Runs passed: 16 of 23.

Time per run: p50 1.9 s, p95 7.7 s. Time to the first tool call: p50 1.1 s, p95 10.5 s.
Peak memory: Chirkut 115 MB, model server 3974 MB.

| Task | Passed | Steps | Seconds | Characters sent | First failure |
|---|---|---|---|---|---|
| time | 1/1 | 1.0 | 11.3 | 4977 |  |
| battery | 1/1 | 1.0 | 1.8 | 5025 |  |
| percent | 1/1 | 1.0 | 2.4 | 5215 |  |
| front-app | 1/1 | 1.0 | 1.6 | 5689 |  |
| calendar | 1/1 | 1.0 | 1.7 | 5121 |  |
| shortcuts | 1/1 | 1.0 | 1.7 | 5497 |  |
| clipboard-read | 1/1 | 1.0 | 1.3 | 5080 |  |
| clipboard-write | 1/1 | 1.0 | 1.6 | 5126 |  |
| find-file | 1/1 | 1.0 | 4.0 | 5723 |  |
| note | 1/1 | 1.0 | 2.4 | 5163 |  |
| reminder | 1/1 | 1.0 | 2.1 | 5138 |  |
| open-app | 1/1 | 1.0 | 1.9 | 5501 |  |
| ax-click | 1/1 | 1.0 | 2.6 | 8971 |  |
| small-talk | 1/1 | 0.0 | 1.5 | 2178 |  |
| hindi-talk | 1/1 | 0.0 | 1.7 | 3098 |  |
| desk-mail | 1/1 | 5.0 | 7.7 | 31552 |  |
| desk-rename | 0/1 | 0.0 | 1.5 | 4481 | desk("files", is: "report-final.txt, budget.xlsx, photo.png") |
| desk-note | 0/1 | 1.0 | 2.4 | 5275 | desk("note", is: "Groceries\nbuy oat milk\ncall the plumber") |
| desk-form | 0/1 | 0.0 | 1.8 | 4525 | desk("signup.name", is: "Asha Rao") |
| desk-canvas | 0/1 | 2.0 | 3.1 | 14530 | desk("canvasHit", is: "red") |
| desk-menu | 0/1 | 1.0 | 2.3 | 9445 | desk("archived", is: "true") |
| desk-two-app | 0/1 | 0.0 | 2.3 | 4521 | windowNumber(bundleID: "com.apple.calculator", 6170.0) |
| desk-settings | 0/1 | 0.0 | 1.5 | 2603 | desk("autoSync", is: "false") |

