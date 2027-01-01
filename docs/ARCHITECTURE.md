# Chirkut: architecture

## Processes

```
Chirkut.app (menu-bar app, unsandboxed)
├── NotchShell        island window, geometry, priority stack
├── AgentBridge       hook server and per-agent adapters
├── MediaKit          now playing                                  (phase 1, later in phase)
├── Assistant         chat UI, tool loop, confirmation gate        (phase 2)
├── ModelRuntime      catalogue, downloader, providers             (phase 2, runs in an XPC service)
├── Voice             speech in and out, wake word                 (phase 3)
├── MacControl        Accessibility actions, screen capture, OCR   (phase 4)
└── BrowserBridge     Native Messaging host for the extension      (phase 5)

chirkut-hook          tiny executable called by agent hooks
chirkut-extension     separate repo, Chrome Manifest V3
```

Model inference runs in its own XPC process so a model that runs out of memory kills that process,
never the island.

## Dependency rule

The app target is the composition root and only wires modules together. Feature modules do not
import each other; shared types live in the module that owns them and are passed in by the app.
Pure logic has no AppKit import.

## Island window

- `NotchPanel`: borderless, non-activating `NSPanel`, level `mainMenu + 3`, on all Spaces and over
  full-screen apps, never key or main.
- `StillSpace`: once the panel is on screen it is moved into a SkyLight space of its own, so a swipe
  between desktops leaves it under the camera (macOS 27.2 and later carry `.stationary` windows along).
  Private calls, looked up while running; when one is missing the panel stays on the desktops.
  `defaults write app.chirkut.Chirkut notch.still -bool NO` turns it off.
- `NotchGeometry.resolve`: a screen has a notch only when `safeAreaInsets.top > 0` and both
  `auxiliaryTopLeftArea` and `auxiliaryTopRightArea` exist. The cutout is the gap between them.
  Otherwise a 190 x 32 pt pill is centred at the top edge.
- `NotchController` re-lays out on `didChangeScreenParametersNotification`.

## Hook channel

The flow for a permission prompt:

1. The agent runs its hook command, which is `chirkut-hook`, with the event JSON on stdin.
2. `chirkut-hook` connects to the socket at `SocketLocation.socket()` and forwards the JSON.
3. Chirkut shows the card. The user answers.
4. Chirkut replies on the same connection; `chirkut-hook` prints the decision in the agent's
   output format and exits 0.

Security rules (CLAUDE.md, rules 2 and 3):

- Socket directory `~/Library/Application Support/Chirkut/run`, mode 0700.
- Socket mode 0600.
- Every accepted connection: `getpeereid`, reject unless the uid equals ours.
- Each hook invocation is its own connection, and the open connection is the pending request.
  `PermissionRequest` input carries no `tool_use_id`, so nothing is keyed on it.
- If the socket is missing, refuses, times out, or replies with anything unparseable,
  `chirkut-hook` prints nothing and exits 0, so the agent falls back to its own prompt.

Prior art and its mistakes are in docs/research/notch-landscape.md: claude-hud used a 0777 socket
in `/tmp` (any local process could approve), and claude-remote-approver used a public ntfy topic
as the only secret.
