# Chirkut

A notch companion for macOS. One island at the top of your screen for:

- **Coding agents.** Claude Code, Codex, Gemini CLI and Antigravity sessions, their state, and
  their permission prompts and questions. Approve, deny or answer from the notch.
- **Media.** What is playing, with controls.
- **An AI assistant.** Type or talk to it. It runs on models you download to your Mac, or on your
  own API keys, and it can drive your Mac and, through the companion extension, Chrome.

Status: **phase 1 feature-complete.** Agent sessions, approvals, questions, usage and now
playing work; signing and notarization wait on an Apple Developer account.
See [docs/ROADMAP.md](docs/ROADMAP.md).

## Requirements

- macOS 26 or later, Apple Silicon.
- Swift 6.2+ toolchain. Xcode is optional: the app builds with the Command Line Tools.

## Build and run

```bash
swift build          # compile
scripts/test.sh      # unit tests (swift test, retrying the CLT macro-plugin flake)
swift run Chirkut    # launch; quit from the bird icon in the menu bar
scripts/package.sh   # dist/Chirkut.app and dist/Chirkut-<version>.dmg (ad-hoc signed)
```

Signed and notarized builds: set `CHIRKUT_SIGN_IDENTITY` (a Developer ID Application identity)
and `CHIRKUT_NOTARY_PROFILE` (from `xcrun notarytool store-credentials`) before
`scripts/package.sh`.

## Layout

```
Package.swift            targets; one per feature area, added when its phase starts
Sources/Chirkut/         the app: composition root only
Sources/NotchShell/      the island: geometry, panel, expand and collapse
Sources/AgentBridge/     coding-agent hooks: wire protocol, socket policy
Tests/                   Swift Testing suites per module
docs/                    product, architecture, roadmap, research
THIRD_PARTY.md           every piece of code copied or adapted from elsewhere
```

Read [CLAUDE.md](CLAUDE.md) before contributing.

## Local signing

Ad-hoc builds lose macOS permissions (Accessibility, Calendar, Microphone) on every rebuild.
A self-signed certificate keeps them:

1. Keychain Access, Certificate Assistant, Create a Certificate: name it
   `Chirkut Local Signing`, type Code Signing.
2. Trust it for code signing only, so macOS's permission service accepts it:
   `sudo security add-trusted-cert -d -r trustRoot -p codeSign -k /Library/Keychains/System.keychain <exported .pem>`
3. `scripts/package.sh` finds and uses it. If a permission switch shows on but Chirkut is not
   trusted, run `tccutil reset Accessibility app.chirkut.Chirkut` and grant it again.

## Contributing

Issues and pull requests are welcome, including your first open-source contribution.
[CONTRIBUTING.md](CONTRIBUTING.md) walks you through setting up your Mac, making a change and
opening a pull request.

- [Report a bug](../../issues/new?template=bug_report.yml)
- [Suggest a feature](../../issues/new?template=feature_request.yml)
- [Report a security problem privately](SECURITY.md)

In short: keep it native and lean, prefer system events to timers, look at your change with
`CHIRKUT_OPEN_TAB`, and measure anything that runs in the background. Everyone follows the
[Code of Conduct](CODE_OF_CONDUCT.md).
