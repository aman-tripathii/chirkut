# Chirkut design system

Adapted from taste-skill (Leonxlnx/taste-skill, MIT, 2.5.1), which is written for websites. Only
the principles that carry to a native macOS notch app are kept; its page layouts, photography rules
and browser gate do not apply. Every UI change follows this file.

## Colour

- The island is 90 to 95% neutral: black ground, white text at three strengths (primary 100%,
  secondary 60%, tertiary 45%). Colour means state, nothing decorative.
- State colours, one each: orange = needs you, blue = working, green = done, red = risk or error,
  gray = idle. A card carries its state colour only as a dot, a badge or a thin edge.
- No accent colour (the owner, 2026-12-09): never the system accent, never blue, never violet or
  lavender (OKLCH hue 270-330) anywhere in Chirkut, Settings and the chat panel included. Switches
  that are on, selections and the main button are white; the selected row is a stronger fill.
- Real icons keep their own full colours: the session's app (Terminal, iTerm, VS Code, Cursor), the
  agent, the media app. Never a drawn stand-in for a product that has a real icon.

## Type

- System font. Sizes: 13 semibold (titles), 12 (body, buttons), 11 (details), 10 (captions,
  gauges). Monospaced 11.5 only for commands, diffs and paths.
- Numbers that change (timers, percentages, costs) use monospaced digits so they do not jitter.

## Shape and depth

- Two levels, never three: island > card > content. No boxes inside boxes inside cards.
- Radii: island 22 open / 10 resting, card 12, inner panel 8, buttons capsule.
- Depth through fill strength (white 5%, 7%, 12%, 15%), not shadows or borders.

## Motion

- One spring for the island: response 0.38, damping 0.82. State changes ease 0.2 s.
- Every control answers the pointer: buttons brighten on hover and press down (scale 0.96) on
  click; a tappable row lifts its fill on hover.
- Nothing loops unless it means something: the needs-you dot pulses, the equalizer moves only while
  music plays. Respect Reduce Motion: no pulse, no bounce.

## Copy

- Plain words that name the action: "Allow", "Send", "Open terminal". The button says what happens.
- No virtue words (simply, seamlessly, effortlessly), no exclamation marks, no "Oops".
- Errors say what to do next ("Add a key in Settings"), never only what went wrong.
- State lines are short facts: "Working · Edited Auth.swift +12 −3", "Needs approval: git push".
