# Third-party code ledger

Every file that copies or adapts code from another project gets a row here and a header comment
(see CLAUDE.md, rule 1). Dependencies pulled in through SwiftPM are listed separately.

## Copied or adapted code

| File in Chirkut | Source repo @ commit | Source path | Licence | What was taken |
|---|---|---|---|---|
| Sources/CEar/vendor/transcribe.h | github.com/handy-computer/transcribe.cpp @ fcdf11c (v0.6.0) | include/transcribe.h | MIT, (c) 2026 The transcribe.cpp authors | The whole header, unmodified, to call the library through its own types |
| Sources/Assistant/TakeBack.swift (MoveSpotter, PutBack) | github.com/code-savan/veylit 2.6.0 | src/Recents.swift | MIT, (c) 2026 Veylit contributors | Pairing a moved file's old and new place by its file ID, the folders to leave out, and asking Finder to move a file out of the Trash; rewritten |
| Sources/NotchShell/StillSpace.swift | github.com/code-savan/veylit 2.6.0 | src/StillSpace.swift | MIT, (c) 2026 Veylit contributors | Putting the island's window in a SkyLight space of its own so it stays put while desktops slide; the six private calls and their order, with names and comments rewritten |
| Sources/CEar/ear.c (the speaker-embedding declarations) | github.com/k2-fsa/sherpa-onnx @ v2.0.3 | sherpa-onnx/c-api/c-api.h | Apache-2.0 | The config struct and eleven function signatures |

## Vendored projects (unmodified, built and bundled)

| Folder in Chirkut | Source repo @ commit | Licence | Used for |
|---|---|---|---|
| ThirdParty/mediaremote-adapter | github.com/ungive/mediaremote-adapter @ 9e9dcbe4f05e322a35e818c256b3e960c3a74f28 | BSD-3-Clause, (c) 2025 Jonas van den Berg and contributors | Reading macOS's Now Playing record (browsers, any app). Built by scripts/build-mediaremote.sh, bundled in Contents/Resources/MediaRemote with its LICENSE. Removed from the copy: .git, .vscode, scripts/. |

## Artwork

| File | Made by | Notes |
|---|---|---|
| design/icon/app-icon.png, design/character/*.jpg, design/character/puppet/parts | The owner, with Google Gemini (2026-12-07) | Check Gemini's terms for commercial use before a public launch |
| design/icon/app-icon-small.svg, the menu bar mark (ChirkutMark.swift) | Drawn in this repository, after the same character | |
| design/icons/*.svg (the Settings icons) | Drawn in this repository by design/icons/draw.py, in the pencil style of the character art | |
| design/fonts/Kalam-Bold.ttf, Kalam-Regular.ttf | Indian Type Foundry, from github.com/google/fonts (ofl/kalam) | SIL Open Font License 1.1 (design/fonts/OFL.txt, bundled beside the fonts). Used for the name in the Settings sidebar |
| design/logos/*.svg | gilbarbara/logos@d6960edc1b7309d392c76e40d3a320df7f9ff85c, simple-icons@16.30.0 | CC0-1.0. Per-file source in design/logos/icons-credits.json. The marks are their owners' trademarks, shown only to name the product a setting connects to |

## Prebuilt binaries (downloaded when packaging, bundled)

| Binary | Source and version | Licence | Used for |
|---|---|---|---|
| llama-server and its libraries | github.com/ggml-org/llama.cpp v1.1.1 (build b12977), official macos-arm64 archive, sha256 pinned in scripts/fetch-llama.sh | MIT, (c) 2023-2026 The ggml authors | Running downloaded chat models on this Mac. Bundled in Contents/Resources/llama with its LICENSE, re-signed with Chirkut's identity. |
| Mithi v2 Flash voices (optional download, not in the app) | huggingface.co/Oomni/mithi-v2-flash @ 1fc0dd6, every file's sha256 pinned in Sources/Assistant/VoicePack.swift; Python packages pinned in packaging/voices/mithi/requirements.txt | Apache-2.0 (model and code). Its text reading uses espeak-ng (GPL-3.0), downloaded with it and run as a separate process. **Before selling Chirkut: have this arrangement checked, or replace espeak-ng** |
| Supertonic 3 voices (optional download, not in the app) | huggingface.co/Supertone/supertonic-3 @ 3cadd1e, every file's sha256 pinned in Sources/Assistant/VoicePack.swift | OpenRAIL-M: commercial use allowed; its use restrictions (no harm, deception, impersonation, medical advice) must be passed on to users, as Settings does at the Download button |
| packaging/voices/supertonic/main.mm and SupertonicText | adapted from supertone-inc/supertonic @ 1e9799e, swift/Sources/Helper.swift | MIT, (c) 2025 Supertone Inc. |
| ONNX Runtime 1.32.0 (the Supertonic helper's library) | github.com/microsoft/onnxruntime, official osx-arm64 archive, sha256 pinned in scripts/build-supertonic.sh; its notices ship beside it | MIT, (c) Microsoft Corporation. Its usage reporting is turned off, and the helper has no network |
| QuickJS-ng qjs-wasi.wasm | github.com/quickjs-ng/quickjs v0.18.0, official release asset, sha256 pinned in scripts/fetch-quickjs.sh | MIT, (c) 2017-2026 Fabrice Bellard, 2017-2024 Charlie Gordon, 2023-2026 Ben Noordhuis and the quickjs-ng contributors | The run_javascript tool's engine, run on WasmKit. Bundled in Contents/Resources/quickjs with its LICENSE |
| transcribe.cpp 0.6.0 libraries (libtranscribe, ggml) | github.com/handy-computer/transcribe.cpp v0.6.0, official macos-arm64-metal archive, sha256 pinned in scripts/fetch-ear.sh; its licences ship in Contents/Resources/EarLicences | MIT | The second recogniser (SecondEar.swift). Bundled in Contents/Frameworks/Ear, re-signed with Chirkut's identity, loaded into the app |
| sherpa-onnx 2.0.3 C API and its ONNX Runtime | github.com/k2-fsa/sherpa-onnx v2.0.3, official osx-arm64-shared-no-tts-lib archive, sha256 pinned in scripts/fetch-ear.sh | Apache-2.0 (sherpa-onnx), MIT (ONNX Runtime, Microsoft) | The voice print. Same bundling as above. **Ship their licence and notice files with a public release** |
| Qwen3-ASR 0.6B, Q4_K_M GGUF (download, not in the app) | huggingface.co/handy-computer/Qwen3-ASR-0.6B-gguf, converted from Qwen/Qwen3-ASR-0.6B @ 5eb1441 | Apache-2.0 | The second recogniser's model. **Before shipping: the app's own download with a pinned sha256** (installed by hand on the owner's Mac for now) |
| 3D-Speaker CAM++ zh_en 16k advanced, ONNX (download, not in the app) | sherpa-onnx release speaker-recongition-models, sha256 53cab20b…4574b; original iic/speech_campplus_sv_zh_en_16k-common_advanced | Apache-2.0 (model card). Training data undisclosed; its English part may come from VoxCeleb, whose site says CC BY-SA. **Before selling: legal read on whether share-alike reaches trained weights** | The voice print model |

## SwiftPM dependencies

| Package | Version | Licence | Used for |
|---|---|---|---|
| Sparkle | 2.11.0 | MIT | Signed app updates (embedded by scripts/package.sh) |
| WasmKit (WasmKit, WasmKitWASI) | 0.5.1, pinned exactly | MIT, (c) the SwiftWasm contributors | Running QuickJS-ng for the run_javascript tool, in-process, with no file system or network |
| swift-argument-parser, swift-syntax | 1.8.2, 604.0.0 (resolved through WasmKit) | Apache-2.0 | WasmKit's own developer tools only; not linked into Chirkut |

## Online data services

| Service | Terms | Used for | What is sent |
|---|---|---|---|
| LRCLIB (lrclib.net) | Free public API | Lyrics (timed ones are kept in this Mac's Caches folder) | Title, artist, album, length |
| Open-Meteo (open-meteo.com) | Free for non-commercial use; data CC BY 4.0, credit link shown in the widget; commercial use needs a paid plan | Home weather | The typed city (geocoding), then its coordinates |
