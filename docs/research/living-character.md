# A living Chirkut: research and plan (2026-12-07)

The owner's direction: the character must not be still pictures. It roams around the notch, comes
out, does things and reacts to events. Later, with the voice agent, it roams the whole screen,
listens, talks back and carries out tasks. All of it only when the user turns it on in Settings.

## What the reference products do

| Product | Where it lives | What is worth taking | Licence / price |
|---|---|---|---|
| MicroJoyz (microjoyz.com) | Walks along the Dock and screen floor | Drag and throw with gravity; speech bubbles through the day; reminders; an optional AI companion as a paid tier | Closed; $9.99 once, AI $7.69 a month |
| Dockitty (dockitty.app) | Dock; can walk the screen and nap on windows | Walks on the wallpaper, not over apps; right-click for actions; paw prints; drag and drop; "occasionally does something cute" | Closed; about $5 |
| Cupcake (0xnyn/cupcake) | Dock | A Dockitty clone: two moods only. Little to learn | No licence: do not copy |
| Mac Pet (mac-pet.com) | Menu bar or beside the notch, on black so "the notch extends" | The closest to Chirkut: active while you work, asleep on breaks; claims under 1% CPU | Closed; $9.99 |
| Pets Therapy (pets-therapy.com) | Screen bottom, Dock, sits on windows | Behaviours built from small reusable parts; gravity; random events; right-click menu; double-click for hearts; nothing decays or dies | Closed; free with a paid tier |
| OpenPets (OpenPetsHQ/openpets) | Anywhere, Electron | Reacts to coding agents. Reactions are a shared vocabulary (thinking, success, error, idle, greet, celebrate) that each pet maps to an animation, with a fallback. Clips have an intro, a loop and an outro. Speech comes from fixed, safe lines, never from prompt or output text. The pet must never slow the agent | MIT: ideas and code usable with attribution |
| Goose (RealEmmettS/goose) | Whole screen | Idle life (meander, excursions), moods by local time, leaves terminals and editors alone, walks off screen when stopped, calm mode | PolyForm Noncommercial: do not copy |

## What this means for Chirkut

1. Chirkut already has what the others lack: live events (agents, music with real beat levels,
   meetings, focus timer, quiet mode). The character is the face of those events.
2. The character is the owner's own drawings, cut out of their paper background
   (scripts/cut-character.swift), 96 pt tall. A version drawn in code was tried and rejected: it
   lost the fur and the charm. Each drawing is one pose, so it moves like a paper cutout; smooth
   walking needs extra frames of the same pose.
3. A state machine with a small reaction vocabulary, events on top of an idle life.
4. Safe speech only: fixed lines, never agent text.
5. Rules from the best of them: off by default; never over a fullscreen app; never blocks clicks
   except on the character itself; calm mode; respects Quiet; walks off when turned off.

## Phases

- A. (built 2026-12-07, Sources/NotchShell/Creature) Around the notch: lives in the notch, walks along its lower edge, peeks, sits, sleeps; reacts
  to agent events, music, quiet mode; eyes follow the pointer; click to pet; drag and drop.
- B. Speech bubbles and more actions (carrying a finished session's banner, knocking for approval).
- C. With the voice agent: roams the whole screen, listens, talks, shows what it is doing.
