# Hands and yield: Phase 2 results, 2026-12-15

What Phase 2 of the desktop-agent plan built, and what each piece measured, on a MacBook Pro, Apple M5, 16 GB, one display.
Every check ran inside the app against Suite Desk (`Sources/suite-desk`), never against the owner's own windows. The PRs are
stacked in this order: #59, #60, #61, #62, #63, #64, #65, #66, #67.

## The person comes first (#59)

`InputArbiter` watches mouse, key and scroll input through `NSEvent`'s global monitor (Accessibility only; no event tap to
time out) and tells Chirkut's own input from the person's by the tag `TaggedEventPoster` stamps in `eventSourceUserData`.
Moving the mouse while Chirkut thinks is fine; input in the last 0.5 s holds back its first action; once it acts, any input
stops it for the rest of the request.

| Yield bench, 200 scripted trials (`CHIRKUT_YIELD_BENCH`) | Result |
|---|---|
| Person noticed | 200 of 200 |
| Agent posts after the person moved | 0 |
| Chirkut's own tagged moves taken for the person | 0 |
| From the person's event to Chirkut stopping | 8.9 ms p50, 9.7 ms p95, 11.4 ms worst |

The first run of the bench had 1 miss and 1 leaked post; both were the bench's own fault (an untagged move-back and a stale
pointer reading), fixed before the numbers above.

## Hands

| Piece | PR | Checked live |
|---|---|---|
| Menu bar: `ui_menus`, `ui_menu_choose` (Accessibility, no pointer; Quit, Log Out and the like refused) | #60 | desk-menu passed in one step on Gemma 4 E4B and Apple Intelligence, after failing on every brain |
| Pointer fallback in `ui_click` for elements with no press action, after a hit test | #61 | Suite Desk's Star control (listed, not pressable): clicked by pointer, state changed |
| `click_text`: OCR finds the text, a tagged pointer click lands on it | #61 | "Save Draft": one draft saved |
| `ui_type` falls back to Unicode key events (chunks of 20 UTF-16 units, never splitting a character) and pasting above 200 characters, never with Secure Input on | #62 | Devanagari, emoji with skin tone, a family emoji and 2,000 characters into a field that refuses Accessibility values: 2,029 of 2,029 characters, 1.9 s |
| Escape twice, anywhere, stops the answer, acting and speech | #63 | 5 of 5 long answers stopped, about 250 ms after the first press (presses 120 ms apart) |
| `ui_drag` (onto a ref, or onto any element found by name) and `ui_hover` | #65 | The card landed in Done; the hover registered |

Every synthetic press arrived tagged in every check (Suite Desk logs the tag of what it receives).

## Clicks (click rehearsal, `CHIRKUT_REHEARSE`, #54 on main)

20 tagged clicks into Suite Desk's canvas: 20 of 20 hit the aimed circle; the app received each 1.5 ms p50 and 3.4 ms p95
after it was posted. The first click of a run took 15.2 ms, and in an earlier run the first click was lost: pointer tools
check that a click landed rather than assume it.

## Agent behaviour

- **Act, don't ask (#64).** The local brain handed the work back in every Suite Desk run ("can you give me another
  snapshot?", "I will now click that checkbox" and stopping). A control request that ends like that is sent back with a
  note, at most twice. Gemma 4 E4B, 8 Suite Desk tasks, 2 runs each: 4 of 16 runs without, 7 of 16 with.
- **Loop guard across snapshots (#67).** Refs change with every snapshot, so a button pressed again after each one
  escaped the repeat check (LFM3 pressed Calculator's 7 eleven times). The guard now compares element numbers.

## The suite itself

- **Model server memory (#66).** The report counted the server's resident size, which includes the mapped model file:
  6,085 MB for Gemma 4 E4B, against a footprint of 1.57 GB (vmmap). It now reports the footprint, with the resident size
  beside it.
- **A clean Calculator (#67).** Calculator keeps its display between launches; every Calculator task started from an
  earlier one's digits. The suite now clears it.

## Scoreboard with the whole stack (23 tasks, one run each)

| Brain | Morning baseline | With the stack |
|---|---|---|
| Gemma 4 E4B | 16 of 23 | 18 of 23 |
| Apple Intelligence | 15 of 23 | 16 of 23 |
| LFM3 1.7B | 14 of 23 | 15 of 23 |

One run per task: single tasks move run to run; the Suite Desk tasks are where the stack shows.

## Not done

- Click accuracy on a second display and in a scaled display mode (one display here).
- The canvas task: clicking a shape with no text and no Accessibility element needs a vision model (Phase 6).
- The two-app Calculator task: models now start from 0 but still mis-key digits.
