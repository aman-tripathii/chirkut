# Contributing to Chirkut

Thanks for wanting to help. Bug reports, ideas and pull requests are all welcome, and so is
your first ever contribution to an open project. This guide takes you from a fresh Mac to an
open pull request.

## Ways to help

- **Report a bug:** [open a bug report](../../issues/new?template=bug_report.yml).
- **Suggest a feature:** [open a feature request](../../issues/new?template=feature_request.yml).
- **Report a security problem:** do not open an issue. Follow [SECURITY.md](SECURITY.md).
- **Send a fix or a feature:** read on.

## Contributor Licence Agreement

Contributions are accepted under the [Contributor Licence Agreement](CLA.md): you keep your
copyright and allow your work to be offered under the AGPL-3.0 and the commercial licence.
Add the agreement line from CLA.md to your pull request description.

## The rules that matter most

1. **Native and lean.** Swift, SwiftUI and AppKit, built with Swift Package Manager. Do not
   add a dependency without asking in an issue first. Most features need none.
2. **Events over timers.** Prefer a system notification (NSWorkspace, distributed
   notifications, CoreAudio listeners, Accessibility observers) to polling. When polling is
   the only option, poll slowly and only while the result is on screen.
3. **Measure background work.** Anything that runs while the island is closed needs a number:
   CPU at rest before and after (`top -pid $(pgrep -x Chirkut) -l 5 -stats cpu`). Put it in
   the pull request.
4. **Privacy first.** Nothing leaves the Mac unless the feature needs it, the user turned it
   on, and the settings say what is sent and where. Message text, lyrics, health of the Mac and
   agent prompts are never logged or sent to a model without the user asking.
5. **Licence hygiene.** Chirkut is AGPL-3.0 and also sold under a commercial licence
   ([LICENSING.md](LICENSING.md)), so every line must be licensable both ways. Never paste code
   from a GPL, AGPL or unlicensed project, even a small piece. Permissive code (MIT, BSD, Apache-2.0) may be adapted with a provenance header and a
   row in [THIRD_PARTY.md](THIRD_PARTY.md). Copy layouts and ideas, never assets.
6. **Small pull requests.** One change per pull request, with tests.

## Set up your Mac

You need macOS 26 or later on Apple Silicon and Xcode 27 or its Command Line Tools
(`xcode-select --install`). The code uses the macOS 27 SDK, so Xcode 26 cannot compile it.

```bash
git clone https://github.com/aman-tripathii/chirkut.git
cd chirkut
swift build
scripts/test.sh          # unit tests; retries a known Command Line Tools macro flake
swift run Chirkut        # quit from the bird icon in the menu bar
```

`scripts/package.sh` builds `dist/Chirkut.app` and a disk image. Without a signing identity
the app is ad-hoc signed, and macOS forgets permissions such as Accessibility on every rebuild.
The README's "Local signing" section sets up a certificate that keeps them.

## Make your change

1. Create a branch: `git checkout -b fix/short-description` (or `feat/...`, `docs/...`).
2. Write a failing test first when the change has logic. Tests use Swift Testing; prefer one
   `@Suite` per file. Keep views thin and put the logic where a test can reach it
   (NotchShell, MediaKit, Assistant and friends).
3. Run `scripts/test.sh` until it is green.
4. **Look at it.** UI changes need a screenshot or a short screen recording. To open the island
   on a tab without touching the pointer:

   ```bash
   scripts/package.sh
   open dist/Chirkut.app --env CHIRKUT_OPEN_TAB=music --env CHIRKUT_NO_HOVER=1
   ```

   Tabs: `home`, `agents`, `chat`, `music`, `calendar`, `prompter`, `settings`. Extra states:
   `done`, `finished`, `charging`, `connected`, `home-edit`, `prompter-run`, `sample`.
5. Check that nothing private is in your screenshot (other windows, file names, messages).
   Add `--env CHIRKUT_DEMO=1` for pictures you will share: it shows stand-in plan usage and
   weather city, hides your real coding sessions, saves nothing, and waits 20 seconds before
   opening the tab so Home's graphs and weather can fill in. It also hides the lyric line under
   the closed notch. For a recording, start Chirkut in demo mode without a tab, start recording,
   then show a state at once with `open -g chirkut://demo/finished` (any name above works).

## Open a pull request

- Explain what changed and why, in plain words. Link the issue.
- Fill in the checklist in the pull request template.
- Keep commit messages descriptive: a short first line, then what and why.
- A maintainer reviews it. Expect questions; they are about the code, not about you.

## Code style

- Follow the code around you. Doc comments say why, not what.
- Accessibility identifiers on interactive views, kebab-case (`home-weather-city`).
- User-facing text: short, plain, no jargon. Say what happens, not how it works.

Everyone taking part follows the [Code of Conduct](CODE_OF_CONDUCT.md).
