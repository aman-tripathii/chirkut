# Island v2: everything in the notch

The owner's direction (2026-12-02): no separate windows. Hovering the notch expands it into one
panel with tabs; chat, music, calendar, agents and settings all live there. References he shared:
NotchNook Pro (tab bar under the island: Nook, Music, Calendar, Tray, Prompter, AI Agents; agent
progress checklist with the permission card beside it; reply field after "Done") and Droppy
(modular surfaces you toggle, "Claude finished" banner, compact live activities). They are
references for structure and feel only: none of their assets, art or code is used.

## States

1. **Resting:** the bare notch, or wings beside it showing the single most important live
   activity, by priority: an agent needs you (app icon, orange dot) > an agent works (app icon,
   spinner) > music plays (artwork, equalizer).
2. **Peek:** an alert opens the island briefly on its subject (approval, question, finished) and
   folds back on its own.
3. **Open:** hover. A tab bar sits under the content; the last tab used is remembered. The island
   stays open while the pointer is over it or while it holds the keyboard (typing).

## Tabs

| Tab | Content |
|---|---|
| Agents | Session list; the selected session shows its step checklist (✓ done, ✋ waiting) with the waiting card beside it, then the last answer with an inline reply. Gauges (5h / 7d) on top |
| Chat | The assistant: transcript, provider picker, input. In the island |
| Music | Artwork, title, artist, progress with times, previous / play-pause / next |
| Calendar | Upcoming events (EventKit, after Calendar permission), join links |
| Settings | Only what changes on the go: Claude Code connection, sounds, shortcuts, answer questions in the notch, and "All settings…" |

## Rules

- docs/DESIGN.md applies: neutral island, colour only for state, real app icons, press feedback.
- An alert always wins: a waiting card switches to the Agents tab when it peeks.
- Tabs can be hidden in the Settings window's Island pane (Droppy's modularity); Agents and
  Settings always stay.
- Revised 2026-12-02 by the owner: one real window is allowed, for Settings. Things set once
  (API keys, on-device models, which tabs show, later chat history and widgets) live there, in a
  normal window with a sidebar. Chirkut shows a Dock icon only while it is open.
- Size: open island 640 x 340 pt, content scrolls inside.
