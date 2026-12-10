# Handy: what it offers Chirkut's listening (2026-12-09)

Source: https://github.com/cjpais/Handy, shallow clone at `bd77b22` (2026-12-07), version 0.10.3, in
`/private/tmp/claude-501/s/413728079124/scratchpad/refs/handy`. Nothing was built, installed or run. Two dependency
crates were downloaded as source tarballs from crates.io for reading only (`refs/crates/handy-recorder`,
`refs/crates/transcribe-cpp`), and the transcribe.cpp C++ repo was shallow-cloned for reading (`refs/tcpp`).

## Licence and what it is

- Handy: **MIT**, "Copyright (c) 2025 CJ Pais" (`LICENSE`). Reusable with the notice.
- handy-recorder 0.1.2 (its microphone crate): **MIT** (`Cargo.toml` license field). Uses a cpal fork, `handy-cpal 0.18.2`.
- transcribe.cpp / transcribe-cpp 0.6.0 (its speech engine): **MIT**, "Copyright (c) 2026 The transcribe.cpp authors".
- earshot (its second VAD): **MIT OR Apache-2.0** (crates.io).
- Model weights each carry their own licence (table below). Several are not OSI licences.

Handy is a push-to-talk dictation app: press a key, speak, release, the text is pasted at the cursor. Tauri 2 desktop app,
Rust back end, React front end, Windows, macOS, Linux. All speech-to-text is local through transcribe.cpp (ggml, GGUF
files, Metal on Apple Silicon, `Cargo.toml` target table for `aarch64-apple-darwin` enables feature `metal`). Optional
LLM clean-up afterwards (cloud providers, or the system's on-device model through a Swift bridge, `swift/apple_intelligence.swift`).

It does not do hands-free listening, wake words, echo cancellation, noise suppression, speaker filtering or barge-in. Its
problems are a different shape from ours: one person, a key held down, then a batch transcript. Most of its value to us is
the engine (transcribe.cpp) and its model benchmarks, plus a few macOS audio details.

## Microphone capture (macOS)

- Capture lives in the external crate handy-recorder. CoreAudio through cpal. Opens the device at its own OS format and
  resamples to what the app asks (FFT resampler, `rubato = "=5.0.0"` pinned "so resampled output never changes",
  `capture/resampler.rs:73-90`).
- Config used: 16 kHz, mono (average of channels, or one chosen channel), chunks of exactly one VAD frame
  (`managers/audio.rs:500-513`). `RecorderConfig::speech()` default is 480 frames (30 ms), `types.rs:24-34`.
- Device choice: system default, a named device, or a separate "clamshell microphone" used when the lid is closed.
  Lid state comes from `ioreg -r -k AppleClamshellState -d 4` looking for `"AppleClamshellState" = Yes`
  (`helpers/clamshell.rs:9-26`, used at `managers/audio.rs:675-692`). Device id is cached and re-resolved once on failure
  (`audio.rs:698-762, 983-998`).
- Watchdog in handy-recorder (`capture/engine.rs:65-79`): open 10 s, no audio after open 10 s ("Bluetooth devices can take
  seconds"), stall 5 s during a recording, check every 50 ms. System sleep is detected and not counted as a stall
  (`capture/watchdog.rs`).
- Digital silence: the sink records whether every sample was exactly zero and the app says "microphone sends only silence"
  instead of returning an empty transcript (`audio_toolkit/audio/sink.rs:174-178`, `161`; PR #2486 merged).
- Readiness: the start chime plays only after the first real audio chunk arrives, not on `play()`
  (`actions.rs:620-668`). An open PR (#2388, by the maintainer) waits for the first non-zero sample, because a Bluetooth mic
  can deliver zeros first.
- Always-on vs on-demand: default is on-demand with an optional lazy close after 30 s idle (`STREAM_IDLE_TIMEOUT`,
  `audio.rs:21, 784-806`). Always-on is a hidden debug setting. Issue #1283: on-demand open took 489-591 ms on macOS 26.3,
  Apple Silicon, so the first words were lost and 6 of about 20 short takes had zero samples. The maintainer's answer:
  turn on the always-on mic. A commenter described the standard fix (engine running, ring buffer of the last 600 ms,
  splice it in on the key press).
- Short takes: under 1 s of audio is zero-padded to 1.25 s before decoding (`audio.rs:1405-1414`).

### Bluetooth and AirPods

- "AirPods mode" (`take_headset`): while recording from a Bluetooth headset mic, play a silent output stream on the same
  headset so macOS routes the headset to this Mac (`handy-recorder backend/cpal/mod.rs:323-386`). The headset's output
  device is found through `kAudioDevicePropertyRelatedDevices`, falling back to matching the Bluetooth address in the UID
  (`backend/headset_macos.rs:24-75`). Bluetooth is detected by `kAudioDevicePropertyTransportType` equal to
  `kAudioDeviceTransportTypeBluetooth` or `...BluetoothLE` (`headset_macos.rs:77-81`).
  Reason: #1990, when an iPhone plays through the same AirPods, the Mac's AirPods mic opens without error and delivers only
  zeros (fixed by #1991).
- Still open: #2472, AirPods mic goes flat a few seconds into a recording with AirPods mode on (8 of 13 takes on one day,
  0 of 6 on the built-in mic). #646, playing the feedback chime makes AirPods hand off from another device.
- #1885: using the headset mic switches the headset to its two-way call profile, lowering playback quality. Handy only
  documents it (README) and suggests the built-in mic with headphones for output.

## Muting other audio while recording

- Optional "mute while recording" sets the default output device's mute switch through CoreAudio
  (`kAudioDevicePropertyMute`, selector `'mute'`, scope `'outp'`), "well under a millisecond instead of about 140 ms per
  osascript run", with osascript fallback when the device has no settable switch (`managers/audio.rs:103-211`).
  It snapshots the previous mute state and only unmutes if the system was not already muted (`audio.rs:326-335, 862-900`).
- Mute is applied after the start chime, so audio playing on the Mac during the chime leaks into the first words
  (#2168, open PR adds "mute immediately"). USB interfaces without a mute switch: #998 open, #1503 open PR for ducking
  instead of muting.

## VAD

Files: `audio_toolkit/vad/{mod,silero,smoothed,earshot}.rs`, `audio_toolkit/audio/sink.rs`, `managers/audio.rs:426-495`.

- Silero VAD v6.2, bundled as `resources/models/silero-vad-v6.2-F32.gguf`, run on CPU through transcribe.cpp, one thread,
  512-sample frames (32 ms at 16 kHz). Threshold **0.3** (`managers/audio.rs:22`). LSTM state reset per recording
  (`silero.rs:79-87`).
- Alternative: earshot (pure Rust, about 8 KiB state, 256-sample frames = 16 ms), threshold **0.5**
  (`audio.rs:23`, `earshot.rs:5`). Input clamped to [-1, 1] because the resampler can ring past full scale.
- Smoothing wrapper (`smoothed.rs`), timings in ms converted to frames rounding up (`vad/mod.rs:5-18`):
  - pre-roll `VAD_PREFILL_MS = 450` (15 Silero frames)
  - onset `VAD_ONSET_MS = 60` (2 consecutive voiced frames before speech starts)
  - hangover `VAD_OFFLINE_HANGOVER_MS = 450`, `VAD_STREAMING_HANGOVER_MS = 1650` for streaming models
- VAD here only trims silence out of a push-to-talk take. It never decides when a turn ends.
- #963: a user on Apple M4 lost speech tails and fixed it by lowering the Silero threshold from 0.3 to 0.15; the
  maintainer said he prefers "a more permissive VAD". #1229 (closed, not merged): an RMS floor of 0.005 after VAD to stop
  Whisper hallucinating on near-silence; the maintainer refused a constant in the hot path without a tunable.

## Activation

Global shortcut with three modes (`settings.rs:173-186`): toggle, push-to-talk, and "hold or toggle" (default; decided by
`hold_threshold_ms`). Optional cancel shortcut registered only while recording. Wake word (#618, openWakeWord) and
"hands-free always-on with a transcript-prefix gate" (#1469, Silero segmentation, paste only if the text starts with the
wake word) were both closed unmerged. Feature freeze: the maintainer is not taking new features.

## Speech-to-text engines and models

All through transcribe.cpp, run in a separate worker process supervised by the app, so a crash or a hung GPU driver does
not take the app down (`engine_supervisor/supervisor.rs:1-15`). First Metal use compiles ggml's shader library, "~15 s after
an install or update" (`supervisor.rs`, `HELLO_TIMEOUT` comment).

Catalog: `src-tauri/src/catalog/catalog.json` (verbatim copy of the `@handy-computer/models` package 0.5.0). Accuracy is
FLEURS test, Q8_0. Speed in the catalog is on a Ryzen 4750U, so for Apple Silicon I took the M4 Max Metal figures from
transcribe.cpp's model docs (`refs/tcpp/docs/models/*.md`, 11 s clip, Q8_0).

Hindi-capable models, sorted by FLEURS Hindi error (the project's own measurement):

| Model | Weights licence | Q8_0 size | FLEURS hi error % | FLEURS en % | Speed | Biasing |
|---|---|---|---|---|---|---|
| Voxtral Small 24B | Apache-2.0 | 25.8 GB | 7.40 | 3.55 | too big | instruct only |
| Qwen3-ASR-1.7B | Apache-2.0 | 2.19 GB | 7.84 | 3.23 | M4 Max Metal 243 ms / 11 s (45x) | vocabulary + context prompt |
| nemotron-3.5-asr-streaming-0.6b | OpenMDW-1.1 | 751 MB | 8.61 | 7.90 | M4 Max Metal 76 ms / 11 s (144x), streaming | none in streaming |
| Voxtral Mini 3B 2507 | Apache-2.0 | 5.0 GB | 8.93 | 3.89 | ~1x on Ryzen | instruct only |
| Qwen3-ASR-0.6B | Apache-2.0 | 850 MB | 12.68 | 4.23 | M4 Max Metal 147 ms / 11 s (75x) | vocabulary + context prompt |
| Voxtral Mini 4B Realtime | Apache-2.0 | 4.7 GB | 14.44 | 6.27 | streaming, slow | none |
| whisper-large-v3 | Apache-2.0 | 1.67 GB | 17.06 | 4.03 | | initial prompt |
| whisper-large-v3-turbo | MIT | 886 MB | 18.85 | 4.38 | | initial prompt |
| Fun-ASR-MLT-Nano | other | 891 MB | 23.07 | 5.02 | | vocabulary |
| whisper-medium | Apache-2.0 | 832 MB | 26.09 | 4.64 | | initial prompt |
| whisper-small | Apache-2.0 | 270 MB | 42.05 | 6.51 | | initial prompt |

Caveats: FLEURS Hindi is read speech in Devanagari. It says nothing about Hinglish written in Latin letters, about names,
or about distance and room noise. No model in the catalog claims Hinglish.

Parakeet v3 / Ultra (25 European languages, no Hindi) and the English Parakeet models are the app's defaults
(`catalog/mod.rs:42-53`). Moonshine models are English (and a few single other languages), 35-296 MB.

Other roles in transcribe.cpp worth knowing:
- Language ID: VoxLingua107 ECAPA-TDNN, Apache-2.0, 45 MB, used by Handy only to pick among the user's own languages,
  minimum 0.5 s of speech, "unsure" below a 1.5 likelihood ratio (`language_detection/mod.rs:68-73`).
- End of turn: Smart Turn v3.2 (BSD-2) and SAVA (Apache-2.0, 40 ms frames, streaming, also scores speech, default cut-off
  0.9) (`refs/tcpp/docs/turn.md`). Handy does not use either.
- Diarization: Sortformer 4-speaker streaming and a multi-talker Parakeet, both under the model vendor's open model licence
  (not OSI; read before any commercial use), English-focused.

## Custom words (names)

Two mechanisms (`managers/transcription.rs:1292-1296, 1377-1383, 1614-1651, 1689-1749`):

1. **In the decoder**, when the model supports it (PR #2284): transcribe.cpp's `vocabulary` field.
   Per family (`refs/tcpp/docs/prompting.md`):
   - Whisper: terms joined with ", " into the initial prompt (PR #1035 brought this to Handy).
   - Qwen3-ASR: terms joined with spaces into the system message. The 0.6B model "echoes the dictionary into the output
     more often than the 1.7B" (`refs/tcpp/docs/models/qwen3-asr-0.6b.md:21`).
   - Parakeet TDT/RNN-T: phrase boosting. Terms are tokenised, put in an Aho-Corasick automaton over token ids; once the
     model starts a term on its own, each further matching token gets **+3.0 logit** (`kVocabularyBoost`,
     `refs/tcpp/src/arch/parakeet/model.cpp:922-991`). The first letter's case is also matched flipped. It "changes which
     word is written, never whether one is, so it cannot invent speech on silence". Offline only; streaming ignores
     terms with a warning.
2. **After decoding**, only when the model took no vocabulary: fuzzy replacement (`audio_toolkit/text.rs:79-220`).
   N-grams of 1-3 words, keys lowercased and stripped to ASCII alphanumerics, length gate 25% (at least 2 characters),
   score = normalised Levenshtein, multiplied by 0.3 when Soundex codes match, accepted below
   `word_correction_threshold = 0.18` (`settings.rs:671-673`, hidden in a debug menu).

Guard against prompt echo: a transcript that contains three or more of the custom words in list order, covering at least
75% of its words, is treated as no speech (`echoes_vocabulary`, `transcription.rs:1625-1651`; issues #2498, #2465:
Qwen3-ASR answered room noise or white noise by reciting the list). A transcript with no letters or digits becomes empty
(`transcription.rs:1742-1747`).

Fuzzy matching applied to our name: I re-implemented the same scoring in
`/private/tmp/claude-501/s/413728079124/scratchpad/scripts/fuzzy.py` (standard Soundex, may differ slightly from the
`natural` crate). Against "Chirkut": "chiku" 0.286, "chico" 0.571, "nature" 1.0, "sudarshan" 0.889, "shri kuthe" 0.556,
all far above 0.18, so none would be corrected. Near spellings ("chirkoot" 0.075, "churkut" 0.043) would be, and so would
the real word "circuit" (0.129), a false positive. The Soundex boost also caused 2,170 wrong replacements against 92
without it on one user's 1,500 French dictations (#2436); PRs #2475 and #2520 tried to limit it, #2099 proposes Double
Metaphone. Our regex family in `WakeMatcher` already covers more of what we actually hear.

## Latency and memory tricks

- On a key press, the ASR model load and the VAD load start in parallel (`actions.rs:525-535`, PR #1177).
- Model unloads after idle; options never, immediately, 2, 5 (default), 10, 15 min, 1 h (`settings.rs:150-160`); a watcher
  thread keeps the timer fresh while recording (`transcription.rs:304-363`).
- Live decoding while recording for streaming models, or long-form chunking at VAD-found pauses for others
  (`managers/transcription/live.rs`, `chunked.rs`). #2584: a chunk that started in a quiet valley with no preceding speech
  made Parakeet v3 switch language and transliterate Spanish into English words; 26 s of preceding speech gave no English,
  about 1.4 s gave some. Relevant to Hinglish: a fresh decode with no context picks a language badly.

## Text post-processing

Order (`transcription.rs:1689-1749`): text-based language guess (whatlang, only when needed) → script conversion (Chinese)
→ fuzzy custom words → filler removal (universal list "uh, uhm, umm, hmm, mmm..." plus per-language lists; only en/de/fr
have gated lists, no Hindi) → stutter collapse (3+ repeats) → empty if no alphanumerics. Optional LLM clean-up with a
prompt that tells the model not to answer questions in the transcript (`settings.rs:861`).

## Issues and PRs (searched all 1,977 issues and PRs by title, then read 35)

No issue mentions Hindi, Hinglish, India or Indian accents. Nothing on echo cancellation (#331, speakers feeding back into
the mic, closed as not reproducible), noise suppression, distance or other people talking.

| # | Kind, state | What | Why it matters to us |
|---|---|---|---|
| 1283 | issue, closed | macOS on-demand mic open 489-591 ms, first words cut, 6/20 takes empty; fix is the always-on mic | Any path that opens a capture after the wake word loses the first words without a pre-roll |
| 1990 / 1991 | issue / PR merged | AirPods mic delivers only zeros while an iPhone plays through them; silent output stream pulls the headset over | AirPods users of Chirkut hit the same zeros |
| 2472 | issue, open | AirPods mic goes flat seconds into a take, 8/13 in one day | Bluetooth mic still unreliable on macOS |
| 646 | issue, open | Feedback chime triggers AirPods handoff from another device | Our pop/tink sounds could do the same |
| 1885 | issue, closed | Headset mic drops playback to call quality | Prefer built-in mic with headphone output |
| 2154, 2388 | PR closed / PR open | Wait for the first non-zero sample before "ready" on Bluetooth | Cheap guard |
| 2168 | PR, open | Mute before the chime so Mac audio does not leak into the first words | Order of mute vs cue |
| 963 | issue, closed | Silero 0.3 cut tails on M4; 0.15 fixed it for the reporter | Permissive threshold for soft speech |
| 1229 | PR, closed | RMS floor 0.005 against Whisper hallucination on near-silence | Whisper-family models need a speech gate |
| 2498, 2465, 2506 | issues / PR merged | Qwen3-ASR recites the custom-word list on noise or silence; guard added | If we bias a model with "Chirkut", silence can come back as "Chirkut" |
| 1035, 2284 | PRs merged | Custom words moved into the decoder (Whisper prompt, then transcribe.cpp vocabulary) | Bias inside decoding, not after |
| 2436, 2475, 2520, 2099 | issue / PRs | Soundex boost rewrites short ordinary words | Fuzzy rewrite is risky |
| 1833, 2179 | issues, closed | Custom words "do not work" until the hidden threshold is raised | Same |
| 2584 | issue, closed | Chunk with no preceding speech switches language | Keep context for re-decoding |
| 2588 | issue, closed | English with one word from another language came out as gibberish (macOS 27.2, M2); "model specific" | Code-switching is a weak spot for these models too |
| 1983 | issue, closed | Parakeet drops the last word; decoder bug fixed upstream | |
| 1469, 618, 2026 | PRs, closed | Hands-free mode, wake word, continuous dictation; all refused under the feature freeze | No hands-free code to borrow |
| 1766 | PR, closed | Software input gain | Not merged |

## Ranked against Chirkut's weak spots

Already covered in `docs/research/listening-and-interruption.md` and siblings, not repeated: Smart Turn v3, Silero for
end of turn, AUSoundIsolation/RNNoise/DeepFilterNet, mute after own sounds, contextual strings on DictationTranscriber
(already in `WakeWord.swift:245-247`), Maya Transcribe, Oriserve Hinglish Whisper, IndicConformer.

1. **Name misheard: a second opinion that biases the decoder (medium-high, untested).** transcribe.cpp (MIT, C API, Metal)
   gives real vocabulary biasing that Apple's transcriber does not: Qwen3-ASR takes "Chirkut" in its system message, and
   Qwen3-ASR-0.6B (Apache-2.0, 850 MB Q8_0, 590 MB Q4_K_M) decodes 11 s in about 147 ms on an M4 Max. Use it only on short
   clips the energy gate already passed when Apple's text has a near miss or no name, and only on speech Silero confirms.
   Danger, documented: Qwen3-ASR prints the vocabulary on noise or silence (#2498, #2465), worse on 0.6B. Handy's guard
   needs three or more terms, so it does nothing for a single name. Same lesson as OpenJarvis #1301: bias plus a VAD gate,
   never bias alone. Parakeet's boost is the safer design (it cannot invent a word) but no Parakeet model speaks Hindi.
   Evidence: `refs/tcpp/docs/prompting.md`, `refs/tcpp/src/arch/parakeet/model.cpp:922-991`,
   `transcription.rs:1614-1651`, `refs/tcpp/docs/models/qwen3-asr-0.6b.md:21, 120-132`.
2. **Hinglish: a measured shortlist for an A/B against Apple (medium, needs our clips).** The catalog's FLEURS Hindi numbers
   rank Qwen3-ASR-1.7B (7.84%), nemotron-3.5 streaming (8.61%, 751 MB, streaming, OpenMDW-1.1) and Qwen3-ASR-0.6B (12.68%)
   far ahead of Whisper large-v3 (17.06%) and turbo (18.85%). Correction to our earlier note that "every streaming model
   with a Swift-callable runtime lacks Hindi": nemotron-3.5-asr-streaming lists hi-IN and runs through transcribe.cpp's C
   API. None of these is measured on Hinglish in Latin letters, and #2588 shows code-switching can produce gibberish. Run
   our recorded Hinglish turns through Apple, Qwen3-ASR-0.6B/1.7B and nemotron-3.5 and compare before deciding.
   Evidence: `src-tauri/src/catalog/catalog.json` (`results`), `refs/tcpp/docs/models/nemotron-3.5-asr-streaming-0.6b.md:39, 143-155, 195-215`.
3. **First words lost at a capture handover (medium).** If Chirkut switches from the AVCaptureSession path to the
   voice-processing AVAudioEngine when a conversation starts, #1283's numbers (about 0.5 s to open a mic on macOS) say the
   first words after the wake phrase are at risk. Keep a ring buffer of about 450-600 ms on the idle path and prepend it,
   the way Handy's 450 ms pre-roll does inside a take. Evidence: issue #1283, `vad/mod.rs:5`, `smoothed.rs:57-90`.
4. **Bluetooth guards (medium for AirPods users).** Detect Bluetooth by transport type (`headset_macos.rs:77-81`), treat an
   all-zero input as "microphone silent" rather than "nobody spoke" (`sink.rs:174-178`), and expect the AirPods-with-iPhone
   zero-sample case (#1990). This also gives the transport-type check our `SoundOutput.isHeadphones` bug needs, though
   transport type alone still cannot tell a Bluetooth speaker from headphones.
5. **Soft and distant speech: a learned VAD with a low threshold (low-medium).** Handy runs Silero at 0.3 and one user needed
   0.15 to keep soft endings (#963). Earshot (MIT/Apache-2.0, 16 ms frames, 8 KiB) is a tiny alternative. Neither helps
   recognition of distant speech, only gating. Handy has nothing for far-field recognition itself.
6. **Mac's own media talking over the user (low).** CoreAudio output mute in under 1 ms, restoring the user's prior state
   (`audio.rs:117-211, 326-335`). Only removes sound the Mac itself plays. Voice processing already ducks other audio in
   conversations.
7. **Other people talking (none).** Handy has no answer. The only related code is diarization models in transcribe.cpp
   under a non-OSI vendor licence, English-focused.
8. **Fuzzy custom-word rewriting (skip).** Cannot reach "Chiku", "Chico", "Nature" or "Sudarshan" at the default threshold,
   and would turn "circuit" into "Chirkut".

If transcribe.cpp is adopted, Handy's operational lessons transfer: run it in a separate process, load VAD and model in
parallel on first need, unload after a few idle minutes, budget about 15 s for the first Metal shader compile after
install or an OS update.
