<p align="center">
  <img src="docs/images/icon.png" width="112" alt="Chirkut app icon">
</p>

<h1 align="center">Chirkut</h1>

<p align="center">
  A notch companion for macOS. Your MacBook's notch becomes an island that shows what your coding<br>
  agents need, what is playing, and a little character you can talk to and hand small jobs to.
</p>

<p align="center">
  <img src="docs/images/home.gif" width="820" alt="The notch opening on Home: the song playing, CPU, temperature and memory, and the weather">
</p>

<p align="center">
  <a href="https://chirkut.sakama.in">chirkut.sakama.in</a><br>
  Free and open source (AGPL-3.0) · macOS 26 or later on Apple silicon · runs on your Mac, no account
</p>

Status: **beta, in testing with friends.** Everything below works on macOS 27 today unless it
says otherwise. Builds for testers are signed with a free Apple Development certificate, so they
are not notarized yet (macOS asks once to Open Anyway). See [docs/ROADMAP.md](docs/ROADMAP.md) for
what comes next.

## See it

<table>
  <tr>
    <td width="50%"><img src="docs/images/permission.gif" alt="A permission prompt from a coding agent sliding out of the notch, with Deny and Allow"></td>
    <td width="50%"><img src="docs/images/finished.gif" alt="A banner sliding out of the notch: Claude finished, with its last message"></td>
  </tr>
  <tr>
    <td>Allow or deny a coding agent's request without leaving what you are doing.</td>
    <td>A banner when an agent finishes, with what it said.</td>
  </tr>
</table>

<p align="center">
  <img src="docs/images/agents.png" width="700" alt="The Agents tab: a Claude session's steps, its answer, a Reply box, and plan usage meters">
  <br><sub>The Agents tab: each session's steps and answer, Reply, and your plan usage.</sub>
</p>

### Meet Chirkut

<p align="center">
  <img src="docs/images/chirkut-waving.jpg" width="120" alt="Chirkut waving">
  <img src="docs/images/chirkut-saluting.jpg" width="120" alt="Chirkut saluting">
  <img src="docs/images/chirkut-guarding.jpg" width="120" alt="Chirkut guarding a lock">
  <img src="docs/images/chirkut-shocked.jpg" width="120" alt="Chirkut shocked">
  <img src="docs/images/chirkut-sleeping.jpg" width="120" alt="Chirkut sleeping">
</p>

<p align="center">
  <img src="docs/images/chirkut-dancing.gif" width="420" alt="Chirkut under the notch, moving to the music">
</p>

<p align="center">
  Let Chirkut out of the notch and it waves when an agent needs you, cheers when one finishes,<br>
  dances to your music, and naps when you go quiet. Say "Hey Chirkut" to talk to it.
</p>

## What it does

**Coding agents**
- Claude Code (terminal, VS Code and Cursor extensions) and Codex: sessions, their steps and
  state, permission prompts and questions. Allow, deny or answer from the notch.
- Kiro: Allow or Deny for every permission Kiro would ask about, plus session start and finish.
- Cursor's own agent: sessions, when they work and when they finish. Approvals stay in Cursor.
- GitHub Copilot (CLI, and VS Code's agent, whose hooks are in preview): the same as Cursor. Built
  from GitHub's docs, not yet tried with a live Copilot session.
- A weekly recap card: hours, sessions, prompts, lines and approvals (numbers only, on your Mac).
- Plan usage meters, a finished banner with Reply, and New session (Claude Code, Codex) with an
  optional worktree.

**Music**
- What is playing in any app macOS lists as Now Playing (Spotify, Apple Music, Chrome, Brave,
  Safari, VLC and more), with artwork and controls.
- Volume, a choice of speakers and headphones, and a two-finger swipe to skip. A second player, such as
  Spotify under a video in the browser, has its own row.
- Time-synced lyrics from LRCLIB, swept word by word, in the Music tab and under the closed
  notch. Optional: lyrics in English letters for Hindi, Punjabi and other scripts.
- Optional: level bars that move with the real sound (off by default; asks for System Audio
  Recording, listens only to the app playing the song, saves and sends nothing).
- A banner when headphones or a speaker connect, with the battery: left, right and case for earbuds.

**Home**
- Widgets you pick, up to four: Now Playing, CPU, temperature and RAM, headphones (every paired pair with its
  batteries, connected with one click), a Focus timer (five more minutes
  with one click, and it can keep the Mac awake), weather for your city, the coding agent that needs you, and to-dos.

**More tabs**
- Calendar (read only): today, the week ahead, Join for video calls, and a heads-up banner
  before each meeting.
- Chat: an assistant on Apple Intelligence, your own API key, or a model that runs on your Mac:
  one you download in Chirkut, or one you already have from Ollama, LM Studio or the terminal.
  ⌃⌥C opens it ready to type; hold ⌃⌥V to talk, and it can read the answer aloud.
- Prompter: a teleprompter that scrolls at your speed or follows your voice.

**Acting on your Mac**
- Ask in Chat or by voice, and Chirkut works in your apps: it reads the window, clicks, types, drags
  and picks menu items, with an outline on the spot it is about to use.
- It asks first before anything that cannot be undone, such as sending, deleting or paying. Settings ›
  Assistant › Ask before every action makes it ask every time.
- Stop it with the Stop button, by saying "stop", or by pressing Escape twice.
- With a cloud model, it works from a window's text. Pictures of windows go to the cloud only if you turn
  on Let cloud models see windows, and never from password managers,
  Keychain Access, Messages, WhatsApp, Telegram or Signal.

**Jobs** (early)
- A job is a task with several steps that Chirkut checks at the end. Write it in Chat:

  ```
  job: Make a note called Groceries in Notes with milk, eggs and bread
  done when: Notes shows "Groceries"
  every: saturday at 10
  ```

- `done when:` is how Chirkut knows it finished. Without it, Chirkut asks you to check. `every:` repeats
  the job, and `when idle` runs it only while you are away. Leave both out to run it once, now.
- By voice: "Hey Chirkut, start a job to fill the signup form". It reads the goal back, says how it is
  going, takes corrections ("no, the second row") and asks you for a yes before a risky step.
- A scheduled run that nobody watches refuses to send, delete, pay or submit, and tells you so.
- Steps that worked can become a skill for the next job like it, once you approve them in Settings › Jobs.
- Expect misses. With the model that runs on your Mac (Gemma 4 E4B), Chirkut finishes about 3 in 10 of our
  own test jobs. A cloud model can plan a job or take over a stuck step, if you allow it.

**The character** (off by default: Settings › Chirkut › Let Chirkut out of the notch)
- Chirkut comes out of the notch and lives on your screen. It types while your agents work, waves
  when one needs you, cheers when one finishes, dances to your music, reads and naps.
- Hold ⌃⌥V and tell it: "go sit on the left", "come here", "scroll down", "what's the weather",
  "find the file invoice", "open YouTube", "click on Pull requests", "check my email". Anything else
  it asks the assistant.
- Optional: say "Hey Chirkut" and no key is needed (keeps the Mac's microphone on, heard on your
  Mac only, nothing saved).
- Optional: it walks to the spot and points before each click, then nods or shrugs at the result.
- Quick phrases: your own commands. "Hey Chirkut, focus" can turn on Quiet for an hour and pause
  the music; "Hey Chirkut, standup" can open your notes or run a shortcut.

**File shelf**
- Drag files onto the notch and it opens to take them. They stay where they are. A screenshot's thumbnail or a picture
  from a web page gets a copy, so it does not vanish.
- Say what to do with them: summarise, rename, move, zip, convert pictures. Chirkut can reach only the files on the
  shelf, never overwrites one, can undo each change, and asks before anything goes to the Trash.
- Zip, To JPEG and AirDrop buttons that need no model. Drag a file out again to use it elsewhere.

**Clipboard history** (off by default: the notch's Clipboard tab)
- Text, links, files and pictures you copied, to search, pin, copy again or paste (⌃⌥H). A picture is found by
  the words in it. Or ask: "what was that link I copied this morning?"
- Kept on your Mac only, for 1, 7 or 30 days. Copies a password manager marks as secret, and keys
  Chirkut recognises, are never kept. macOS asks you to allow it: Privacy & Security, Paste from Other Apps.

**Undo**
- Closed an app, or moved, renamed or trashed a file in Finder by mistake? ⌃⌥Z brings it back; press again for the one
  before. Or add the Undo widget to Home, or say "reopen the app I closed". It never replaces a file.
- Only names and places are kept, in memory, for 24 hours. Turn it off in Settings › Tools.

**Notifications**
- Message banners (off by default): WhatsApp, Messages and other notifications shown in the
  notch with Open, and Reply where the app offers it.
- Quiet for an hour (⌃⌥Q), every night, or by itself while your screen is shared: no sounds, no message banners, nothing opens by itself.
- Charging, downloads and other short live activities beside the notch.
- The volume and the display's brightness beside the notch for a moment when you change them. macOS still
  shows its own; turn Chirkut's off in Settings › Notch.

**Make it yours**
- Settings › Notch: glass, black or tinted theme, glass clarity, accent colour, text size, open and
  closed width, corners, animations, which tabs to show, and what the closed notch shows.
- Settings › Chirkut: its mood, its voice and its size on screen.
- Settings › You: your name, what Chirkut remembers about you, and past chats.
- Works on displays without a notch as a floating glass card.

## Privacy

There is no account, no tracking and no analytics. Chirkut goes online only for these:

| Feature | What is sent, and where |
|---|---|
| Lyrics | The song's title, artist, album and length, to lrclib.net |
| Weather | The city you type or ask about, to open-meteo.com |
| Wikipedia (on by default) | What you ask about a person, place or thing, to wikipedia.org |
| Web search and reading pages | Your search or the page's address, to context.dev, with your own key |
| Cloud chat | Your messages, what Chirkut remembers about you, and what its tools read for the task, to the provider whose key you added |
| Cloud help for jobs (off by default) | The goal and steps to plan a job, or the window's text to take over a stuck step |
| A job's web service | What the job needs, only to the domains you list in the job with `allow:` |
| Downloads | Models and voices, from huggingface.co, when you press Download |

Your voice is turned into text on your Mac. Tool servers and coding agents you connect talk to their own
services, and links you ask it to open load in your browser. [THIRD_PARTY.md](THIRD_PARTY.md) has the
terms of the lyrics and weather services.

## Install (testers)

1. Open the DMG and drag Chirkut into Applications.
2. Open it once. When macOS says it cannot check the app, open System Settings › Privacy &
   Security and press Open Anyway.
3. Connect your coding agents in Settings › Coding agents.

For Chirkut to use other apps, allow it in System Settings › Privacy & Security: under System & App
Protection Override on macOS 27.3 or later, and under Accessibility before that. If it is already in the
list but Chirkut says it is off, remove it with "−" and add it again.

Requires macOS 26 or later on Apple silicon. The DMG carries a "Read Me First" with each
permission and why it is needed.

## Build from source

You need macOS 26 or later on Apple silicon and Xcode 27 or its Command Line Tools: the code uses the
macOS 27 SDK, so Xcode 26 cannot compile it.

```bash
swift build                                    # compile
scripts/test.sh                                # unit tests (retries a Command Line Tools macro flake)
swift run Chirkut                              # launch; quit from the Chirkut face in the menu bar
scripts/package.sh                             # dist/Chirkut.app and a DMG (the first run downloads llama.cpp and other engines)
CHIRKUT_SIGN_IDENTITY=dev scripts/package.sh   # a DMG for testers (see below)
```

`scripts/package.sh` signs with your Apple Development certificate when it finds one, else the
"Chirkut Local Signing" certificate, else ad-hoc. Apple Development is preferred because it has a
team ID: macOS then lets each new build read Chirkut's saved API keys without asking for the login
password again (it ties Keychain items to a build's hash when there is no team). Notarized builds: set `CHIRKUT_SIGN_IDENTITY` to a Developer ID Application
identity and `CHIRKUT_NOTARY_PROFILE` to a `xcrun notarytool store-credentials` profile.

### Local signing

Ad-hoc builds lose macOS permissions (Accessibility, Calendar, Microphone) on every rebuild.
A self-signed certificate keeps them on your own Mac:

1. Keychain Access, Certificate Assistant, Create a Certificate: name it
   `Chirkut Local Signing`, type Code Signing.
2. Trust it for code signing only, so macOS's permission service accepts it:
   `sudo security add-trusted-cert -d -r trustRoot -p codeSign -k /Library/Keychains/System.keychain <exported .pem>`
3. `scripts/package.sh` uses it when there is no Apple Development certificate, or always with
   `CHIRKUT_SIGN_IDENTITY=local`. If a permission switch shows on but Chirkut is not
   trusted, run `tccutil reset Accessibility app.chirkut.Chirkut` and grant it again.

### Builds for testers

```bash
CHIRKUT_SIGN_IDENTITY=dev scripts/package.sh   # signed with your Apple Development certificate
```

A free Apple ID in Xcode (Settings, Accounts, Manage Certificates, Apple Development) is enough.
Testers still press Open Anyway once (notarization needs the paid program), but macOS keeps
their permissions across updates. Do not send builds signed with the local certificate: only
your Mac trusts it, and macOS rejects it for permissions elsewhere. If the identity shows as not
valid, Apple's "WWDR G3" intermediate is missing from the keychain
(https://www.apple.com/certificateauthority/AppleWWDRCAG3.cer).

## Layout

```
Package.swift                 one target per feature area
Sources/Chirkut/              the app: composition root, tabs, settings
Sources/NotchShell/           the island: geometry, panel, layout, appearance, all island views
Sources/AgentBridge/          coding agents: hook protocol, socket server, installers, translators
Sources/MediaKit/             Now Playing (system and AppleScript), lyrics, audio devices
Sources/Assistant/            chat providers, tools, jobs, skills, schedules, voice, message banners
Sources/CEar/                 the C bridge to the second speech recogniser
Sources/CalendarKit/          EventKit, read only
Sources/BundleTools/          runs helpers bundled in a downloaded app
Sources/BrowserBridge/        the channel to a companion browser extension (not released yet)
Sources/chirkut-browser-host/ the helper the browser starts to reach Chirkut
Sources/chirkut-hook/         the command agents run; translates Kiro, Cursor and Copilot events
Sources/chirkut-cli/          hook status, install and uninstall per agent; model downloads
Sources/suite-desk/           a stand-in app the job tests run in, so they never touch your files
training/                     a notebook and data for teaching a small model Chirkut's tools
ThirdParty/                   vendored permissive code (see THIRD_PARTY.md)
Tests/                        Swift Testing suites per module
docs/                         product, design, roadmap, research
```

## Contributing

Issues and pull requests are welcome, including your first open-source contribution.
[CONTRIBUTING.md](CONTRIBUTING.md) walks you through setting up your Mac, making a change and
opening a pull request. Changes reach `main` through pull requests only.

- [Report a bug](../../issues/new?template=bug_report.yml)
- [Suggest a feature](../../issues/new?template=feature_request.yml)
- [Report a security problem privately](SECURITY.md)

In short: keep it native and lean, prefer system events to timers, look at your change with
`CHIRKUT_OPEN_TAB`, and measure anything that runs in the background. Everyone follows the
[Code of Conduct](CODE_OF_CONDUCT.md).

## Licence

Chirkut is free and open source under the [GNU AGPL-3.0](LICENSE). A [commercial licence](COMMERCIAL.md)
is available for closed-source use. The Chirkut name and character art are not covered by
either licence ([TRADEMARKS.md](TRADEMARKS.md)). Details in [LICENSING.md](LICENSING.md).
