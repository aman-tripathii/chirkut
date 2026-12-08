# Third-party code ledger

Every file that copies or adapts code from another project gets a row here and a header comment
(see CLAUDE.md, rule 1). Dependencies pulled in through SwiftPM are listed separately.

## Copied or adapted code

| File in Chirkut | Source repo @ commit | Source path | Licence | What was taken |
|---|---|---|---|---|
| _none yet_ | | | | |

## Vendored projects (unmodified, built and bundled)

| Folder in Chirkut | Source repo @ commit | Licence | Used for |
|---|---|---|---|
| ThirdParty/mediaremote-adapter | github.com/ungive/mediaremote-adapter @ 9e9dcbe4f05e322a35e818c256b3e960c3a74f28 | BSD-3-Clause, (c) 2025 Jonas van den Berg and contributors | Reading macOS's Now Playing record (browsers, any app). Built by scripts/build-mediaremote.sh, bundled in Contents/Resources/MediaRemote with its LICENSE. Removed from the copy: .git, .vscode, scripts/. |

## Artwork

| File | Made by | Notes |
|---|---|---|
| design/icon/app-icon.png, design/character/*.jpg, design/character/puppet/parts | The owner, with Google Gemini (2026-12-07) | Check Gemini's terms for commercial use before a public launch |
| design/icon/app-icon-small.svg, the menu bar mark (ChirkutMark.swift) | Drawn in this repository, after the same character | |

## Prebuilt binaries (downloaded when packaging, bundled)

| Binary | Source and version | Licence | Used for |
|---|---|---|---|
| llama-server and its libraries | github.com/ggml-org/llama.cpp v1.1.1 (build b12977), official macos-arm64 archive, sha256 pinned in scripts/fetch-llama.sh | MIT, (c) 2023-2026 The ggml authors | Running downloaded chat models on this Mac. Bundled in Contents/Resources/llama with its LICENSE, re-signed with Chirkut's identity. |
| Mithi v2 Flash voices (optional download, not in the app) | huggingface.co/Oomni/mithi-v2-flash @ 1fc0dd6, every file's sha256 pinned in Sources/Assistant/VoicePack.swift; Python packages pinned in packaging/voices/mithi/requirements.txt | Apache-2.0 (model and code). Its text reading uses espeak-ng (GPL-3.0), downloaded with it and run as a separate process. **Before selling Chirkut: have this arrangement checked, or replace espeak-ng** |

## SwiftPM dependencies

| Package | Version | Licence | Used for |
|---|---|---|---|
| _none yet_ | | | |

## Online data services

| Service | Terms | Used for | What is sent |
|---|---|---|---|
| LRCLIB (lrclib.net) | Free public API | Lyrics (timed ones are kept in this Mac's Caches folder) | Title, artist, album, length |
| Open-Meteo (open-meteo.com) | Free for non-commercial use; data CC BY 4.0, credit link shown in the widget; commercial use needs a paid plan | Home weather | The typed city (geocoding), then its coordinates |
