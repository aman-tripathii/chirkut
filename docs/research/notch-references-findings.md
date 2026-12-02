# What the notch projects teach (read 2026-12-02)

Read from boring.notch, Atoll, dynamicnotch (all GPL-3.0: ideas only unless ledgered), OpenNotch
(MIT) and fazm (no licence file). References are commit SHAs and files in those repos.

## Worth doing, ranked

1. **Keyboard only when typing.** Atoll a2638a4: a panel that is always key steals the keyboard
   from the front app, and over a fullscreen app leaves the menu bar showing after close. Make
   `canBecomeKey` true only for tabs and fields that type (Chat, reply, Other, New session);
   remember the front app on open and hand activation back on close (`NSApp.yieldActivation`,
   then `activate`). OpenNotch (MIT, Notch.swift) does the same Spotlight-style.
2. **Hover by hit-testing, with dwell and grace.** OpenNotch polls the pointer at 20 Hz and
   toggles `ignoresMouseEvents` so clicks pass through outside the shape; about 0.35 s dwell to
   open, 0.7 s grace to close, held open while a menu tracks. boring.notch uses 0.3 s. Keep the
   window at one size (Atoll 4e1e827) and gate or slow the poll when idle.
3. **Music artwork today.** AppleScript already in use can return Spotify's `artwork url` and
   Music's `data of artwork 1`; listen for `com.spotify.client.PlaybackStateChanged` and
   `com.apple.Music.playerInfo` instead of polling every 2 s. Optional later: mediaremote-adapter
   (BSD-3, run through `/usr/bin/perl`), which boring.notch and Atoll use on macOS 26 for every
   player.
4. **Permissions on first use, status in Settings.** OpenNotch asks for nothing during
   onboarding; each feature asks when first used, and Settings lists every permission with why,
   status and an action. Automation status without a prompt: `AEDeterminePermissionToAutomateTarget`
   (noErr allowed, -1744 not asked, -1743 denied). Ad-hoc signed rebuilds lose TCC grants.
5. **Collapse before any system prompt** (OpenNotch `yieldForSystemPrompt`) so TCC dialogs and
   pickers never sit behind the island. Open windows on the next main-loop turn
   (boring.notch 7a76533 crashed otherwise).
6. **Fullscreen detection** with one `CGWindowListCopyWindowInfo` scan confirmed by `AXFullScreen`
   (Atoll f32ad2b); screens without a notch get a drawn notch or none (boring.notch ac307fe).
7. **Energy.** Cap animations (boring.notch c6fe8a2, 24 fps); never `repeatForever` without a
   stop condition (fazm 172b064c held a core at 100% for hours); give every watchdog a ceiling.
8. **Small ones.** Shared date formatters in calendar cells (Atoll b254d95); ignore play/pause
   snapshots for 0.8 s after a user command (dynamicnotch f70dce8); an IME needs `windowLevel()`
   on custom text clients (Atoll ebb5dc8); launch at login with `SMAppService.mainApp`.

## Ideas to keep in mind

Meeting countdown before events (Atoll), conference links from url, location, then notes (Atoll,
as Chirkut does), a Modules page backed by one disabled-set key (OpenNotch), a Permissions page,
drop a file on the closed notch, Droppy's meeting controls (mute, camera, share).
