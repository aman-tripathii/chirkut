# Chirkut: product

## One line

A notch companion that puts your coding agents, your media and an on-device AI assistant that can
drive your Mac in one island at the top of the screen.

## Who it is for

Developers on Apple Silicon Macs who run AI coding agents all day, and who want an assistant that
works offline and keeps their data on the Mac.

## Why it is different

Existing apps do one slice. coucou does agents and chat. OpenBar and Vorssaint do agents plus a
utility suite. boring.notch and Atoll do media and widgets. NotchNook and Droppy are paid and
polished. None combines a local-model assistant that can control the Mac with coding-agent
approvals. That combination is Chirkut.

## Features by surface

### 1. Island
- Wraps the notch on MacBooks; a floating pill on external displays and Macs without a notch.
- Compact slots either side of the notch show the current activity; hover to open.
- A priority stack decides what shows when things compete (an agent waiting beats music).
- Display picker, hide in full screen, hide from screen sharing.

### 2. Coding agents
- Live sessions per agent: project, state (working, waiting for you, done, error), elapsed time.
- Permission prompts with Allow, Deny and Always allow, showing the exact command or diff.
  Risky commands (`rm`, `git push`, `DROP`) are highlighted.
- Answers to agent questions; plan approval.
- Pulse and sound when an agent needs you; click to jump to its terminal or IDE window.
- Plan usage (5-hour and weekly limits) and cost per session.
- Agents: Claude Code first, then Codex, Gemini CLI, Antigravity.

### 3. Media
- Now playing with artwork, progress and controls.

### 4. Assistant
- A small chat panel from the notch or a global hotkey.
- Push-to-talk, then a hands-free voice mode with a wake word.
- Screen context: "what is this error", "summarise this page".

### 5. Models
- A curated catalogue: each model shows size, RAM needed, capabilities (chat, vision, tools,
  speech) and licence.
- Auto-pick: Chirkut reads the Mac's chip and memory and recommends one model per job, then
  downloads it in the background.
- Switch, delete, or add API keys (Anthropic, OpenAI, Gemini, OpenRouter) kept in the Keychain.
- Per-job routing: for example voice on-device, hard questions to the cloud.
- The catalogue is data fetched at runtime, not code, so new models need no app update.

### 6. Mac control
- The assistant opens apps, clicks, types and reads the screen through Accessibility and screen
  capture.
- A confirmation gate stops destructive actions until the user says yes.

### 7. Chrome extension (separate repo)
- Chirkut talks to it through Chrome Native Messaging.
- The extension reads pages, clicks, fills forms and reports tabs; Chirkut owns the brain.
- Chirkut detects whether it is installed and guides installation through the Chrome Web Store.
  Chrome does not allow silent installs for consumers.

## Out of scope for now

Sending files to other devices, a desktops grid, a lock screen card. They are table stakes elsewhere,
depend on fragile private APIs, and pull focus from what makes Chirkut different. The everyday notch
features Chirkut does take on are listed in ROADMAP.md, "Everyday notch".

## Distribution

Notarized DMG with Sparkle updates. Not the Mac App Store: Accessibility control, screen reading
and the hook socket need an unsandboxed app.
