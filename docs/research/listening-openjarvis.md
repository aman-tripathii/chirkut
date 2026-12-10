# OpenJarvis voice stack vs Chirkut: research notes (2026-12-09)

Source: https://github.com/open-jarvis/OpenJarvis, shallow clone at
/private/tmp/claude-501/s/413728079124/scratchpad/refs/openjarvis, commit 9b3e4d38 (2026-12-08).
No OpenJarvis code was run. PR diffs were read via `gh pr diff` and extracted to
/private/tmp/claude-501/s/413728079124/scratchpad/ghdump/ (x<PR>_<file>).

## Licence

- OpenJarvis repo: **Apache-2.0** (LICENSE, standard text). Permissive, so code could be taken with
  attribution, but nothing below needs copying: every idea is small and is restated in our words.
- Unmerged PR code (#1352, #1200, #1289) is contributor code that never landed in the repo. Treat it as
  ideas only.
- Libraries they use or propose, licences checked via GitHub API where marked (v):
  - faster-whisper MIT (v); sounddevice MIT; soundfile BSD-3; numpy BSD
  - Kokoro Apache-2.0 (v), but needs espeak-ng (GPL-3.0) for out-of-dictionary words (pyproject.toml:118-125 comment)
  - Silero VAD MIT (v); Pipecat Smart Turn BSD-2-Clause (v)
  - openWakeWord: code Apache-2.0 (v), **pre-trained models CC BY-NC-SA 4.0** (README line 278, v). Unusable in a commercial product; we do not need it anyway.
  - webrtcvad MIT (proposed in #901 only)

## Verdict on their voice code

**Thin.** What is merged on main is push-to-talk plus read-aloud. There is no wake word, no
hands-free loop, no barge-in by voice, no echo handling and no device selection on main. All the
interesting work (wake word, adaptive VAD, endpointing model, barge-in, echo tail) lives in open or
closed PRs, mostly AI-written, none merged. The best of those (#1352, open) independently arrived
at nearly the same design as ours, which is useful as confirmation and gives a few concrete
improvements.

## What is on main (merged), file by file

### src/openjarvis/speech/voice_io.py (150 lines): capture, silence detection, playback
- Constants (lines 9-15): 16 kHz mono, chunk 1024 samples (64 ms), `_SILENCE_THRESHOLD = 500`
  (absolute int16 RMS, no adaptation), `_SILENCE_SECONDS = 1.5`, `_STARTUP_SILENCE_SECONDS = 5.0`,
  `_MAX_RECORD_SECONDS = 30`.
- `record_until_silence` (29-81): opens a **new** `sd.RawInputStream` on the default device for every
  phrase (59-64). Any chunk above 500 RMS counts as speech; 1.5 s under it ends recording; no speech in
  5 s gives up. No pre-roll (not needed: recording starts before the user talks), no hysteresis, no
  noise floor, no minimum speech length.
- `play_wav` (117-147): `sd.play` + `sd.wait`, blocking, not interruptible except Ctrl-C.
- Library: sounddevice (PortAudio). Default device only; no device choice anywhere.

### src/openjarvis/cli/_voice_chat.py (398 lines): CLI turn-taking (`jarvis chat --voice`)
- Turn: user presses Enter on an empty line to record (201-208), recording stops on silence, then
  transcribe (211-255). Strictly half-duplex: the mic is never open while speaking.
- TTS: reply split at sentence ends, fragments under 20 chars merged (`_SENTENCE_BREAK`,
  `_MIN_SPEECH_CHUNK_CHARS = 20`, lines 21-22, 298-309). First chunk synthesized; it alone decides
  backend fallback, so a failure after audio started never restarts the reply in another voice
  (272-290). `_play_pipelined` (312-395) prefetches exactly one chunk ahead (Semaphore(1), queue
  maxsize 1), cancellation via an Event, producer join bounded to 0.25 s.
- Warm-up (93-118): loads STT and TTS in a background thread at session start; a real "Ok."
  synthesis only for local backends (cloud warm-up would cost money). Synthesis serialized across the
  whole session by a lock (`_synthesize`, 72-91) so a dying reply cannot overlap the next.
- Interruption: Ctrl-C only.

### src/openjarvis/speech/faster_whisper.py (186 lines): STT
- Model `base` default, `float16` with automatic fallback to int8/float32 per device (46-80).
- Writes a temp file per transcription (112-144).
- `hotwords` (126-132): a vocabulary hint for the assistant's name, **always paired with
  `vad_filter=True`** because the hint alone makes Whisper "hear" the name in noise (#1301, #1351).
- STT discovery order: faster-whisper, then OpenAI, then Deepgram (`_discovery.py:13-17`).
- Config: `core/config.py:1623-1638` (`backend=auto`, `model=base`, `tts_backend=kokoro`,
  `voice_id=bm_george`).

### src/openjarvis/server/api_routes.py: HTTP speech routes
- `POST /v1/speech/transcribe` (~1001-1048): optional `hotwords` field, trimmed, max 200 chars,
  forwarded only to backends that declare `supports_hotwords`.
- `_MAX_TTS_CHARS = 5000` cap on synthesis input; TTS backend resolved lazily once, concurrent probes
  coalesced in one shared task.

### frontend (Tauri desktop / web UI)
- `frontend/src/hooks/useSpeech.ts` (92): click-to-start, click-to-stop `MediaRecorder` with
  `getUserMedia({audio: true})` (browser default constraints, which include echoCancellation in most
  engines). Upload to `/v1/speech/transcribe`. No VAD at all.
- `frontend/src/components/Chat/InputArea.tsx:~131`: mic disabled while a reply streams (half-duplex by UI).
- `frontend/src/lib/tts.ts` (170): one shared utterance for the whole app; a monotonically increasing
  `token` fences stale synthesis (107-117); `teardown` detaches handlers before clearing `src` to avoid a
  bogus error event (55-75).
- `frontend/src/components/Chat/ChatArea.tsx:~32-86`: autoplay only on the falling edge of a stream
  (never mid-stream, never on opening old history). So the web UI speaks only after the full reply.
- `frontend/src-tauri/src/lib.rs:2081-2096`: native command forwards audio/webm to the transcribe route.

### Not present on main
Wake word, continuous listening, VAD beyond fixed RMS, endpointing model, AEC, barge-in by voice,
device selection, echo checks.

## Issues and PRs (searched: microphone, wake word, VAD, echo, interrupt, barge, latency, hears itself, voice, speech, whisper, kokoro, tts, macOS)

| # | State | Title | What was learned |
|---|---|---|---|
| 1352 | PR open | feat(desktop): hands-free voice mode with a wake word | Closest design to ours. Details below. Measured: wake word 4/4 after hotwords + fixed language (2/4 before). Latency on i7 CPU: 0.7 s STT + 2.5 s answer + 1-1.7 s to first audio. Whisper language detection on 1 s clips is near random (10-54% confidence; "Jarvis" once came back as Greek), so they pin the language. |
| 1200 | PR closed | real-time spoken replies, Silero VAD + Smart Turn v3 | Streams LLM tokens into sentence TTS: first audio 15-20 s to ~3 s. Turn end via Silero VAD then Smart Turn v3 (BSD-2, 8.7 MB ONNX, ~19 ms/call). Pipecat's 0.2 s pause ended multi-sentence turns after the first sentence, which a half-duplex chat cannot recover from, so they use 0.5 s. 0.4 s echo guard after playback. First audio 2.6-3.0 s after last syllable; turn end detected ~0.6 s after it. Until first audio, commas count as split points. |
| 1289 | PR closed 2026-12-08 | JARVIS voice architecture: wake gating, barge-in, audio wake word | openWakeWord `hey_jarvis` (threshold 0.5, 80 ms frames, 1 s refractory) with transcript fallback; Silero VAD OR energy for barge-in, 3 sustained chunks (~190 ms) trigger stop. Docstring admits: no AEC, monitor hears its own voice on speakers, "works best with headphones". Same constraint as ours. |
| 1378 | Issue open | first word lost with a Bluetooth headset | Reopening the input stream per phrase triggers the Bluetooth hands-free profile switch and drops the first word: 3/10 correct; one stream kept open for the session: 9/10. Opening lazily at the first phrase was still not enough; open it at session start. |
| 519 | Issue closed | silent failure when mic signal is below the VAD threshold | MacBook with lid closed muffles the built-in mic by ~14 dB (mean -33 dB, peak -15 dB); Apple's recogniser returned "No speech detected" for ~40 minutes of normal speech. Same audio +14 dB transcribed fine. Fix shipped in a fork: log peak/mean dB per window and, when a window comes back empty with peak under -25 dB, say "I can barely hear you" instead of a generic failure. |
| 1301 | Issue open | hotwords + VAD filter for faster-whisper | "Jarvis" heard as "Já vi isso" (pt-BR). Hint alone hallucinates the name in noise; hint + VAD filter fixes both. |
| 1351 | PR merged | optional hotwords on /v1/speech/transcribe | Default model heard "Charis, Service, Joris, George"; wake matched 2/10. With hint + VAD filter: 4/4, and noise clips stayed empty. |
| 1052 | Issue open | Hands-free voice mode with animated visual | Explicitly chose half-duplex + tap-to-interrupt over AEC-based voice barge-in: "on laptop speakers the assistant tends to hear itself." |
| 901 | Issue open | Voice Channel with wake word (openWakeWord, webrtcvad) | Proposal only (fork has ~1,650 lines). Lists barge-in, follow-up window and echo gating as future work. A commenter pitches Alkove (Apache-2.0, text-defined keyword, speech start/end, owner-voice filter to suppress TTS echo); vendor self-promotion, unverified. |
| 935 | PR closed | voice interruption in GUI | Barge-in by hotkey/mic button, with a speak token so a stale utterance cannot start after an interrupt, even mid-synthesis. Closed: did not fit the codebase. |
| 668 / 665 | Issues open | barge-in epochs; two-phase authorized response | Spec only. A newer user turn invalidates the old epoch; uncancellable work may not emit audio or side effects after invalidation; after the first audio byte a TTS failure stops audio, never switches voice or replays. |
| 1195 | PR merged | warm speech models and bound generation | Basis of the merged `_voice_chat.py` pipeline (one-chunk prefetch, session-wide synthesis lock, local-only warm-up). |
| 539 | PR merged | `--voice` flag | Origin of `record_until_silence`; 5 s startup silence added in review. |
| 963, 1145, 1048 | PRs merged | read replies aloud in web UI; strip markdown; allow blob playback | Speak-after-finish autoplay, Markdown stripped before TTS. |
| 155, 828, 1024, 1089, 238, 198, 1320 | PRs closed | various wake-word voice pipelines | All unmerged. #155: openWakeWord with energy fallback, wake word during TTS cancels playback. #1089: continuous transcription wake mode with chimes. |
| 1169 | PR closed | clap wake | One-clap cue starts recording. Novel, not merged. |
| 1394 | PR closed | macOS `say` TTS backend | 44.1 kHz to avoid resampling. Irrelevant to us (we already use AVSpeechSynthesizer). |
| 1156 | Issue open | macOS desktop mic button does nothing | Missing NSMicrophoneUsageDescription + audio-input entitlement. Their Mac app has never had working mic capture. |

## PR #1352 in detail (the useful one)

Files (from the PR diff): `frontend/src/lib/voice/utterance-detector.ts`, `wake-word.ts`,
`reply-speaker.ts`, `frontend/src/hooks/useHandsFree.ts`, `frontend/src/lib/mic-level.ts`.

- Capture (useHandsFree.ts ~300-334): `getUserMedia` with `echoCancellation`, `noiseSuppression`,
  `autoGainControl` all true; ScriptProcessor, 2048-sample frames.
- Utterance detector (utterance-detector.ts 52-155):
  - threshold = max(0.01, noiseFloor x 3) x sensitivityScale
  - noise floor: EMA 0.95/0.05, learned **only** in idle phase from non-loud frames, and **not while
    the assistant is speaking** (comment at 104-106: its own voice is not background noise)
  - minSpeechMs 250: loud audio shorter than that (click, cough) is folded back into the pre-roll; a
    "pending" phase is abandoned after 200 ms quiet
  - endSilenceMs 800, maxUtteranceMs 20000, preRollMs 400
  - hysteresis: once in speech, a frame above 0.6 x threshold still counts as speech
- Half-duplex rules (useHandsFree.ts 41-45, 89-99, 191-249, 321-333):
  - `BARGE_IN_SCALE = 2.5`: while speaking, the detector threshold is multiplied by 2.5
  - `ECHO_TAIL_MS = 350`: mic frames dropped for 350 ms after playback stops; also dropped for
    chime length + 350 ms after each chime, and for the ack clip's real duration + 350 ms
  - while thinking or speaking only "<wake word>, ..." counts; anything else is assumed to be its own voice
  - **an utterance keeps the mode it started in**: speech that began while the assistant talked is
    judged with the busy rules even if it ends after playback stopped
  - follow-up window `followUpMs = 8000` without the wake word; the window never expires mid-utterance
    (re-checks every 1 s while the detector is in speech)
  - bare wake word: plays a pre-synthesized "Yes?" (synthesized at startup), else a chime
- Wake matching (wake-word.ts): on the transcript; wake word in the first 4 words after fillers
  (hey, ok, so, um...) or as the **last word** ("What time is it, Jarvis?"); one edit tolerated for
  names of 5+ letters; dismissal and stop phrase lists; Whisper hallucination list ("you",
  "thanks for watching").
- Dead mic (useHandsFree.ts 38-40, 336-341; mic-level.ts): if not a single non-zero sample arrives in
  4 s, report "No audio reached the app from your microphone".
- Speaking (reply-speaker.ts): sentence chunks, min 24 / max 260 chars; **first chunk cut at a comma
  when the first sentence is longer than ~143 chars** (target 110); next chunk prefetched while current
  plays; fall back to the platform voice only if the first chunk fails.
- Debug ring buffer of the last 30 transcripts and 8 clips in memory for diagnosing wake misses.

## Our code (read in full)

- `Sources/Assistant/WakeWord.swift`
  - `WakeMatcher` (15-122): regex family for "hey" variants (17) and phonetic name variants (18);
    taught phrases; name-alone match (22, 30); `isEcho` (61-77): 60% of content-word 4-letter stems
    (or consonant skeletons for Devanagari vs Latin) found in what it said; `isUnfinished`/`isHalf`
    lexical end-of-turn hints.
  - `SpeechGate` (126-151): 0.1 s chunks; loud = level > max(floor x 1.6, 0.0035); floor drops
    instantly, rises at 15%/s when closed and 2%/s when open, capped at 0.05; pause after 1.2 s quiet,
    forced after 20 s. No minimum speech length, no hysteresis.
  - `WakeListener` (153-316): DictationTranscriber `.shortForm`, volatile results; contextual strings
    "Hey Chirkut", "Chirkut" (223); stillness timer 1.8 s on unchanged words (261-267); `forget()`
    finalizes the recogniser's phrase (274-284).
  - `WakeMicrophone` (321-366): AVCaptureSession on the built-in mic only, 16 kHz float, one session
    kept open while listening; re-chunks to 0.1 s.
  - `SoundOutput.isHeadphones` (373-381): true when the default output's transport is Bluetooth or BLE.
  - `WakeEar` (385-455): gate; 5-chunk (0.5 s) pre-roll; `hearsEverything` bypasses the gate during a
    conversation; stats line per second to CHIRKUT_TALK_LOG.
  - `OtherRecorders` (459-482): any other process with running input suspends listening.
- `Sources/Chirkut/HeyChirkut.swift`: `silence = 30` s window (59), 8 s without a judge (353);
  `isInterruption` (265-268): only with echo-free output, not an echo of the current answer, and a stop
  phrase or 3+ words; `isNoise` (271-275); `answered()` (328-349): on speakers waits 0.3 s then
  `forget()`; repeat guard (3 identical orders, 301-303) and same-answer guard (2, 335-337); overheard
  limit 3 (47, 320-325); unfinished-sentence hold 2.5 s, then ask for the rest (283-292).
- `Sources/Assistant/SpokenReply.swift`: sentences spoken as soon as complete while the answer streams
  (40-51, 109-119); pack voices synthesized one sentence after another and scheduled on a player
  (62-83); stop clears the waiting set, which fences late completions (129-147); 700-char spoken limit.
- `Sources/Assistant/VoicePack.swift`: helper process TTS (Supertonic, Mithi), sandboxed without
  network, idle stop after 300 s; `SpeechPlayer` on its own AVAudioEngine (248-272).
- `Sources/Assistant/VoiceInput.swift`: push-to-talk, new AVAudioEngine on the **default input** per
  press (135-142), SpeechTranscriber `.progressiveTranscription`, 60 s limit, 4 s bounded finalize.
- `Sources/Chirkut/CharacterVoice.swift:108-144`: wiring; `isAnswering` = character speaking or chat
  responding; the judge runs on every order not said by name (129).
- `Sources/Assistant/Mind.swift`: grammar-constrained 4-word judge, logprob threshold 0.7 (0.05 for
  music), last 2 turns of context, max_tokens 14.

## Comparison, concern by concern

| Concern | OpenJarvis main | Best OpenJarvis PR | Chirkut | Better |
|---|---|---|---|---|
| Capture | New PortAudio stream per phrase, default device | #1352: one always-open browser stream with AEC/NS/AGC | One always-open capture session on the built-in mic; Bluetooth mic never opened | **Ours.** #1378 proves their per-phrase reopen loses first words on Bluetooth; we avoid both that and the music-quality drop. Exception: our push-to-talk reopens the default input per press. |
| Device selection | None | None | Built-in mic forced; reacts to disconnect, wake, device connect | Ours. |
| VAD | Fixed RMS 500, no floor | #1352: adaptive floor x3, 250 ms min speech, 0.6x hysteresis, floor frozen while speaking. #1200: Silero VAD | Adaptive floor x1.6, no min speech, no hysteresis, floor keeps adapting while it talks | Ours is tuned for hum (1.6 vs 3 is deliberate). #1352 has three cheap refinements we lack. |
| Wake word | None | #1352: transcript, leading or trailing name, edit distance 1, STT hint. #1289: openWakeWord (models non-commercial) | Transcript regex family + taught phrases + contextual strings, leading only | Roughly equal. Theirs handles a trailing name; ours handles mishearings better (learned phrases, phonetic family, Hindi). |
| STT | faster-whisper base, batch after the phrase | Same + hotwords + VAD filter + pinned language | Apple DictationTranscriber, streaming, on-device, contextual strings | Ours: streaming, no model download beyond Apple's, partial text drives UI and early wake. |
| Endpointing | 1.5 s RMS silence | #1200: Silero + Smart Turn v3, 0.5 s pause, 3 s cap. #1352: 800 ms energy | 1.2 s energy quiet or 1.8 s unchanged words, plus lexical "ends on 'the'" hold | Smart Turn is the strongest idea they have, but it is Python/ONNX; our lexical hold covers the commonest case cheaply. Our 1.2-1.8 s is slower than their 0.8 s. |
| Echo | None (half-duplex by UI) | #1352: browser AEC + 350 ms tail mute (also after chimes) + 2.5x threshold while speaking + wake word required + utterance keeps start mode. #1200: 0.4 s guard | No AEC; text-level echo check; 0.3 s + forget() after answers on speakers; name-only interruption on speakers | Ours is stronger at the text level (echo check, repeat guard, same-answer guard). Theirs is stronger at the signal level (tail mute after every sound it makes, frozen floor). |
| Barge-in | Ctrl-C / click | #1352: "Jarvis, stop" or "Jarvis, <new question>". #1289: any sustained speech (fails on speakers by its own admission) | Name on speakers; stop phrase or 3+ non-echo words on Bluetooth output | Ours (more permissive when safe). Same core rule as #1352. |
| TTS playback | Whole reply after it finishes (web); sentence chunks with one-chunk prefetch (CLI) | #1200: LLM tokens streamed to TTS, commas split until first audio. #1352: first chunk cut at a comma | Sentences spoken as the answer streams; pack voices pipelined | Ours ahead of main, on par with #1200, except first-clause splitting. |
| State machine | REPL loop | #1352: off/sleeping/listening/thinking/speaking, 8 s follow-up | Conversation with 30 s window (8 s without judge), LLM judge for who is addressed, overheard limit, other-recorder suspension, lock suspension | **Ours, clearly.** The LLM addressee judge and other-recorder check have no equivalent in any OpenJarvis code. |
| Diagnostics | None | #1352: dead-mic detection, transcript/clip ring buffer. #519: low-signal dB telemetry and spoken warning | CHIRKUT_TALK_LOG (dev only), level meter in Settings | Theirs has user-facing dead-mic and low-signal messages; ours only a dev log. |

## Adoptable ideas (our words, no code copied)

1. **Mute the microphone for a short tail after every sound Chirkut makes, not only after answers.**
   Today only `answered()` on speakers waits 0.3 s and forgets. The "Pop"/"Tink" chimes, the greeting
   ("Yes?"-style line) and character lines that are spoken all reach the mic while `hearsEverything` is
   on. Drop (or do not feed) mic chunks until the end of each played sound + ~350 ms, with the end
   time taken from the real sound length. Evidence: #1352 useHandsFree.ts 41-44, 89-92, 106-122,
   125-139, 326-329; #1200 0.4 s echo guard.
2. **Freeze the gate's noise floor while Chirkut is speaking, and require louder speech then.** Our
   floor keeps adapting during playback, so its own voice raises the floor and makes the first words
   after it ends harder to hear. Do not update the floor while `isAnswering()` on speakers; optionally
   scale the threshold up (they use 2.5x) during playback so only a person talking over it opens the gate.
   Evidence: #1352 utterance-detector.ts 69-80, 104-109.
3. **Judge a phrase by the state it started in.** Record whether Chirkut was answering when the gate
   opened (or at the first `.heard` of a phrase) and apply the answering rules (name required on
   speakers) to that whole phrase, even if its `.pause` arrives after the answer ended. Today the
   0.3 s + forget() covers most of this, but the gap between playback end and forget, and the
   Bluetooth path with no forget, are judged with the "not answering" rules. Evidence: #1352
   useHandsFree.ts 192-196, 330-333.
4. **Tell the user when the microphone delivers nothing or almost nothing.** Two checks: all-zero
   samples for ~4 s (dead or muted device), and a phrase window that ends empty with peak level under a
   floor (their -25 dB). Lid-closed MacBooks muffle the built-in mic by ~14 dB, which is exactly the
   device we force. Surface it in the Settings level row and via the character ("I can barely hear
   you"). Evidence: #519 (measurements and shipped fix), #1352 mic-level.ts and useHandsFree.ts 38-40, 336-341.
5. **Split the first spoken sentence at a comma when it is long.** For pack voices each sentence is
   synthesized whole before playing; a long opening sentence delays first audio. Until the first audio
   has started, treat ", " or "; " after ~100 chars as a sentence end. Evidence: #1352 reply-speaker.ts
   12-48 (target 110 chars, cut only if longer than ~143), #1200 commit 1 description.

Further ideas, lower priority:
- Gate refinements from #1352 utterance-detector.ts: a minimum of ~250 ms loud audio before opening
  (clicks, coughs, keyboard), and hysteresis (0.6x threshold counts as speech once open) so soft word
  endings do not trigger the 1.2 s pause early. Check against the room-hum case before tuning.
- Accept the name at the end ("what time is it, Chirkut"). `WakeMatcher.command` returns what follows
  the last match, so a trailing call yields "". Evidence: #1352 wake-word.ts 88-95.
- Push-to-talk (`VoiceInput.start`) opens a fresh AVAudioEngine on the default input per press. With
  a Bluetooth headset as default input this triggers the hands-free profile switch: music drops to
  phone quality and, per #1378, the first word is often lost (3/10 vs 9/10). When Hey Chirkut is
  running, feed push-to-talk from the already-open built-in capture, or prefer the built-in mic.
- Shorter endpointing: their energy detector ends at 0.8 s, ours at 1.2 s (gate) / 1.8 s (stillness).
  #1200 found 0.2 s too aggressive and settled on 0.5 s with a model; with energy only, 0.8-1.0 s is
  probably the floor. Our `isUnfinished` hold already protects "...to the" cases, which makes a shorter
  pause safer.
- Smart Turn v3 (BSD-2, 8.7 MB ONNX, ~19 ms on CPU) is the one external model worth evaluating for
  end-of-turn; it would need ONNX Runtime or a Core ML conversion. Only if the lexical hold proves weak.

## Findings about our code that OpenJarvis made me check

- **`SoundOutput.isHeadphones` treats any Bluetooth output as headphones (WakeWord.swift:373-381).**
  A Bluetooth speaker would count as echo-free, which enables `isInterruption` by any 3+ words and skips
  the 0.3 s forget in `answered()`. Chirkut would then interrupt itself with its own voice. Conversely,
  wired and USB headphones count as speakers (safe, just more restrictive). Worth checking the device's
  input stream or data source (a Bluetooth headset also exposes an input; most speakers do not) before
  trusting it.
- The "Pop" chime in `answer()` and the "Tink" in `end()` play through the speakers while the mic is
  in `hearsEverything` mode, with no tail mute (see idea 1).
- About AEC: every OpenJarvis attempt at voice barge-in on speakers either relies on browser AEC
  (#1352) or admits it hears itself (#1289 docstring). None solved it natively. Not verified, but
  worth one experiment: Apple's voice processing needs the playback signal as its reference; our TTS
  plays through `AVSpeechSynthesizer` and a separate `SpeechPlayer` engine, while capture is an
  AVCaptureSession. Voice processing on an AVAudioEngine that both captures and plays the TTS (same
  engine, built-in in and out) might behave differently from the configuration that failed with
  "failed to run downlink DSP". Treat as a hypothesis to test, not a fix.
