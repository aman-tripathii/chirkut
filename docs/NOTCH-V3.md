# Notch v3: match the reference set

The reference set is the 20 images in `~/Downloads/chirkut` (NotchNook Pro's site, an Alcove-style
player, a lyrics notch concept). We match their layouts, sizes, states and motion. We never use
their assets: icons are SF Symbols or the real app icons the system gives us, artwork comes from the
playing app. This file overrides docs/DESIGN.md where they disagree (accent fills, glass, rim).

Pixel figures below come from the screenshots, divided by about 1.4 (their menu bar is 52 px tall,
a notched Mac's is 37 pt).

## Shell (every state)

- One black shape pinned to the top edge. Its top corners flare outward into the menu bar (a
  concave shoulder of about 10 pt open, 6 pt resting); its bottom corners are round (about 32 pt
  open, 10 pt resting).
- Open: dark glass. Solid black at the top so the cutout disappears, fading to translucent at the
  bottom where the wallpaper's colour shows through, with a thin light rim on the lower edge.
- Size follows content. Each tab has its own size; nothing shows empty black.
- The menu sits on the camera line's row (since 2026-12-30; before, a capsule floated under the
  notch): half of the tabs against each side of the cutout, Settings last, icons only, so the open
  notch stays narrow and no icon moves from tab to tab. Plan usage and New session go to the right
  end where the island is wide enough (Home), and get a line under the Agents tab where it is not.
  Each tab is as wide as its content needs; an empty chat is short and grows with the first message.
  On a screen without a notch the strip runs from edge to edge and the open tab shows its name.
- Motion (Stageshow's island rules): grow 0.5 s with a slight overshoot; shrink 0.38 s, starting
  0.12 s late so content clears first; content fades in after the shape has grown; the shape's box
  and radii animate together and never stretch the content.

## Per image

| Image | What we build |
|---|---|
| Lyrics sheet, lyrics photo | Lyrics in the Music tab and the compact island: current line with a word sweep, previous and next lines; states for waiting, not found, hover, pulled open. Lyrics from LRCLIB (free, public API). |
| Nook home | A Home tab: music, CPU and battery graphs, a Focus timer with a ruler dial, to-dos. Dividers between columns, one amber accent. |
| Music tab | 76 pt art with the app badge, title and artist, live level meter, centred control row with play/pause in a soft circle, shuffle and open-app on the ends. |
| Prompter | A teleprompter tab: script picker, Scroll or Voice mode, Start with a 3 s countdown, speed and size steppers. |
| Agents with a request | Left: "Progress", the session with its title in the agent's accent, steps with ticks. Right: a 260 pt card, "Run command?", the command in amber mono, Deny, Always, Allow (filled). |
| Agents done | Same place: the card turns into the answer summary with a Reply field. Last row "Done". |
| Collapsed agent | Agent icon left, spinner right, cutout clear. |
| Claude finished, AirPods | A banner: icon with status badge, bold title, grey one-line summary, a ring (check or percentage). |
| Permission, collapsed | Allow and Deny right in the banner, without opening the panel. |
| Charging, download | Sideways live activities: label or icon left, value or icon right. |
| Feature map | The checklist for later phases. |
| Message reply | A message banner with avatar, app badge and a reply field. |
| Widget editing | Edit mode for Home: pick widgets from a tile row, cancel or confirm. |
| Dense home | The Home tab's compact variant. |
| Lock screen player | Out of reach for a third-party app on macOS without private APIs; not planned. |
| Liquid Glass, no notch | On a screen with no cutout the island floats as a glass card. |

## Phases

1. Shell, Music tab, Agents request card, empty states. Done (db69cb9).
2. Done card; collapsed glyphs (spinner, hand, check); banner-only peeks for a finish and a quick
   permission request; Charging. Done. 2b done: a Connected banner with the battery ring when
   headphones or a speaker connect (CoreAudio for the event, the system's Bluetooth report for
   the battery, no new permission), and browser downloads beside the notch (opt-in).
3. Home tab: music, CPU and battery graphs, Focus timer with the minute ruler, to-dos. Done.
   Settings › Appearance: theme (glass, black, tinted), glass clarity, accent, text size (default
   one point smaller), island width, corners, tab names, usage meters, animations, hover delay.
   3b done: the widget editor (pick and order Home's widgets; Home's width follows them).
4. Lyrics from LRCLIB (word-timed when it has them, else line-timed): three lines with a sweep
   in the Music tab, the current line under the resting notch while music plays, and the
   Waiting and No lyrics states. Done. Two switches in Settings › Appearance › Music.
5. Prompter tab: script picker, Scroll (speed 0.5× to 3×) or Voice (follows the reader with
   on-device speech recognition), lock, 3-second countdown, moving lines with the current one
   bright, restart, speed and size steppers, progress line. Scripts edited in Settings ›
   Prompter. The island stays open while it reads. Done.
6. No-notch floating island: a glass card below the top edge with every corner round, a capsule
   at rest, an even wash and a rim all round; Settings › Appearance › Display (Automatic or
   the menu bar display). Done.
7. Message banners: macOS notifications (messaging apps, or all apps) mirrored in the island with
   the sender, text and app icon, Open (presses the banner, opening the conversation) and Reply
   when the app's banner offers one (presses macOS's own Reply; Chirkut never types or sends).
   Off by default, in the notch's Settings tab. Read through Accessibility once a second while
   on. Done. Still to check: a real WhatsApp and Messages banner's actions; typing a reply from
   the island itself waits on that.
8. Dense home widgets (the dense home image): CPU, Temp & RAM (replaces CPU & Battery, since
   the battery already shows in the menu bar: CPU load, CPU temperature as the average of the
   die sensors through IOKit's private HID event API, fails soft to a dash, and memory in use
   like Activity Monitor), Weather (a city the user types; temperature, condition, high and low, next four days),
   and Coding Agent (the session most in need of you, its state and current step). Home shows up
   to four widgets; the picker dims the rest when four are on. Done.
   Weather comes from Open-Meteo: free only for non-commercial apps (no ads, no subscriptions);
   a paid plan (same API, customer-api.open-meteo.com with a key) is needed if Chirkut ever
   charges. CC BY 4.0: the widget links "Weather data by Open-Meteo.com". Only the typed city
   name (once) and its coordinates (every 30 min) are sent; their server logs keep IPs and
   coordinates for 90 days. No location permission.
