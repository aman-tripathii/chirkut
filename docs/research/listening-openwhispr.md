# OpenWhispr: what it offers Chirkut's listening (read 2026-12-09)

Source: https://github.com/OpenWhispr/openwhispr, shallow clone at commit f2bfd57 (2026-12-09), plus two unmerged
pull-request heads fetched read-only: #3154 (hands-free voice calls on the agent window, head d46a7cb) and #2349
(local hands-free voice conversation, head a759472). Nothing was built, installed or run. Paths below are relative
to the clone at /private/tmp/claude-501/s/413728079124/scratchpad/refs/openwhispr.

## Licence and what the app is

- LICENSE: MIT, "Copyright (c) 2024 OpenWhispr Team". App code is reusable with the notice kept.
- Some bundled or downloadable models carry their own licences, recorded in src/models/modelRegistryData.json:
  Ribbon 1 speech model AGPL-3.0, Orukeet CC-BY-SA-4.0, oruk-fourier-2b CC-BY-NC-4.0. Supertonic 3 TTS voices
  (PR #2349/#3154 only) are OpenRAIL-M. The PRs note that `sherpa-onnx-node` statically links espeak-ng (GPL-3.0),
  which they avoid by running models on plain onnxruntime. Vendored mediaremote-adapter is BSD-3-Clause
  (resources/mediaremote-adapter/LICENSE). The echo canceller is built from WebRTC (BSD-3). The Core ML Parakeet
  helper vendors FluidAudio 0.18.5 (scripts/build-macos-parakeet-coreml.js:22-24; FluidAudio licence not checked here).
- What it is: an Electron desktop dictation app (macOS, Windows, Linux). Press a hotkey, speak, text pastes at the
  cursor. Also meeting transcription with diarization, notes, an AI agent window. Stack: Electron + React renderer,
  Node main process, Chromium `getUserMedia` for microphone capture, small native helpers in Swift/C/C++
  (resources/*.swift, native/meeting-aec-helper), local speech via whisper.cpp server and sherpa-onnx server
  (Parakeet, Nemotron, Cohere, Ribbon), Core ML Parakeet via FluidAudio, local LLM via llama-server.
- Shipped dictation is push-to-talk or tap-to-toggle only (src/helpers/hotkeyManager.js:323, 492-493, 679).
  Its wake word was removed (#2182 closed in favour of #3615, merged 2026-12-06). Hands-free conversation exists only in
  the two open PRs.

Plainly: for Chirkut's three weak spots (the name, crosstalk in the room, Hinglish in Latin letters) and for
distance, OpenWhispr has little that is new. It does not use Apple's speech stack at all. Its useful material is
in the meeting pipeline (echo, crosstalk, voice fingerprints) and the unmerged hands-free PRs (turn-taking and
barge-in values measured on real use).

## What Chirkut already does (checked in our tree, so not repeated as ideas)

- `AnalysisContext.contextualStrings[.general] = ["Hey Chirkut", "Chirkut"]` (Sources/Assistant/WakeWord.swift:235-237).
- A misrecognition family for the name plus user-taught phrases (WakeWord.swift:14-41).
- Half a second of pre-roll before the gate opens (WakeWord.swift:124-125), 1.6x floor, 20 s cap.
- Text echo filter against Chirkut's own words including Devanagari vs Latin (WakeWord.swift:59-70).

## 1. Microphone capture on macOS

- Capture is Chromium `getUserMedia`, not a native AVAudioEngine path.
- Dictation turns every browser processing stage off: src/helpers/microphoneSelection.js:6-15
  `echoCancellation: false, noiseSuppression: false, autoGainControl: false, channelCount: 2`. Comments: AGC off
  because Chromium AGC on Windows lowers system mic volume (#476); EC and NS off "to avoid latency and speech
  distortion"; stereo because mono WebM broke silence detection on Linux (#472).
- The hands-free call (PR #3154, src/services/voice/micStream.ts:49-63) flips that: `echoCancellation: true,
  noiseSuppression: true, autoGainControl: false`, mono, 16 kHz AudioContext, 512-sample frames (Silero's window).
  So their echo cancellation for conversation is Chromium's WebRTC AEC on the same renderer that plays the TTS.
- Device selection modes: system, built-in, specific (microphoneSelection.js:4, 89-111). Built-in detection by label
  excludes "bluetooth", "airpods" (src/utils/audioDeviceUtils.ts:10-45). Default device name comes from CoreAudio
  `kAudioHardwarePropertyDefaultInputDevice` (resources/macos-mic-listener.swift:49-80) and is matched to Chromium
  labels after stripping "(Bluetooth)" (PR #3617 fixed AirPods matching).
- Other-app microphone use is detected with `kAudioProcessPropertyIsRunningInput` per process
  (macos-mic-listener.swift:144-195). Chirkut already does this.
- Sample rates: 16 kHz for streaming and recognisers, 24 kHz for meeting audio and the echo canceller.
- Mic warm-up: a warm flag is a timestamp with a 5 s TTL because drivers go cold again
  (src/helpers/micWarmState.js:3); cold open worst case 10-15 s documented, warm-up deadline 15 s (line 8).
  PR #1953: first track gets 2500 ms to deliver audio before it is declared dead; recovery hops keep 600 ms.
- System audio for meetings: Core Audio process tap, `CATapDescription` with `muteBehavior = .unmuted`, private
  aggregate device (resources/macos-audio-tap.swift:50-124), macOS 14.2+.

## 2. Voice activity, silence and gates

- Dictation speech gate, fixed thresholds (src/helpers/localSpeechGate.js:1-4): silence RMS 0.002, speech window
  RMS 0.003 with peak 0.02, strong speech RMS 0.006. Purpose: skip transcribing empty recordings, not segmenting.
- whisper.cpp Silero VAD (ggml-silero-v5.1.2, scripts/download-whisper-vad-model.js:5-8). Defaults
  (src/constants/whisperVad.json): threshold 0.5, min speech 250 ms, min silence 200 ms, max speech 30 s, pad 100 ms,
  overlap 0.5. Off by default for dictation because VAD on pause-heavy speech left Whisper decoding near-silence with
  the dictionary prompt and the transcript became dictionary words (#1454, src/helpers/whisperVadConfig.js:24-33).
- Issue #2998: with Silero VAD on, meeting mic transcripts had about 14 word errors vs about 7 with VAD off over the
  same 24 chunks. VAD split 5 s chunks into sub-second pieces and trimmed 8-11% of audio. Lesson: trimming audio
  before a recogniser costs accuracy.
- Meeting mic gate (src/helpers/meetingMicGate.js:8-11): silence RMS 0.0015 / peak 0.05; "bleed" ceiling RMS 0.018 /
  peak 0.07: a quiet mic chunk while system audio is playing is skipped as bleed.
- Hands-free turn-taking (PR #3154, src/helpers/voiceConversationConfig.js and voiceTurnEndpointer.js):
  - Silero VAD threshold 0.5, min silence 200 ms, min speech 0.15 s ("Stop." over a reply, its onset dulled by echo
    cancellation, stayed under 0.25 s), max speech 20 s, window 512.
  - Smart Turn v3.2 threshold 0.8 ("Pipecat uses 0.5; offline, 0.8 kept the same turn-end speed with fewer
    mid-sentence cuts"), max silence 1200 ms, max turn 30 s, 8 s classifier context, 500 ms pre-roll to classifier.
  - "Background speech (a TV, people nearby) can keep every gap under max silence, so max turn commits at the next
    pause rather than growing one turn without bound" (voiceConversationConfig.js:22-27).
  - Pre-roll before the recogniser: "Parakeet mangles a first word with no lead-in ... Offline: 300 ms cut WER 2.3%
    -> 1.4%" (voiceTurnEndpointer.js:143-147). Chirkut already keeps 0.5 s.
  - Known limits listed in the PR: short noises ("uh") can count as a turn; "I think..." plus a pause can end a turn early.
- PR #2941 (continuous dictation, open): energy segmenter with adaptive floor; 1 s pause ends a phrase; long speech
  cut at the next word gap after 2.5 s or the quietest point by 6 s; pauses trimmed to 300 ms; bursts under 250 ms
  of speech dropped.

## 3. Activation

- Shipped: hotkey push or tap, macOS Globe key listener (resources/macos-globe-listener.swift).
- Wake word history: PR #2182 (closed, then #3615 merged 2026-12-06) removed name-based routing. The detector was
  "283 lines (Levenshtein matching, nine localized vocative tables, CJK normalization, snippet-trigger suppression)"
  and "the main source of 'it answered instead of typing' reports: #1067, #658, #688, #523, #731, #644, #282".
  They chose an explicit hotkey over fuzzy name matching.
- Open requests: #896 VAD-triggered auto start, #751 always-listening warm buffer committed by a key press.

## 4. Local speech engines and models (src/models/modelRegistryData.json)

- whisper.cpp: tiny 75 MB, base 142 MB, small 466 MB, medium 1.5 GB, large 3 GB, large-q5 1.1 GB, turbo 1.6 GB,
  turbo-q5 574 MB. Server flags: `--language auto` (whisper.cpp otherwise defaults to English), `--max-len 4096`
  (src/helpers/whisperServer.js:236-283). Decoder thresholds `entropy_thold 2.8, logprob_thold -1.25` cut
  hallucinated tails from 2.25% to 0.06% over 4,814 dictations (whisperServer.js:59-71, #1458/#1723).
- sherpa-onnx (Parakeet family): parakeet-tdt-0.6b-v3 680 MB (25 European languages, no Hindi), parakeet-unified-en
  631 MB, parakeet-tdt-110m-en 136 MB, nemotron-speech-streaming-en 632 MB, nemotron-3.5-asr-streaming-0.6b 650 MB
  (15 languages including hi, streaming, 560 ms chunk int8 build from the sherpa-onnx release), Cohere Transcribe
  2.0 nano 482 MB and 2.0 3.5 GB (14 languages, no Hindi, Apache-2.0), Ribbon 1 509 MB (AGPL-3.0, no Hindi).
- Core ML Parakeet via FluidAudio 0.18.5 (resources/macos-parakeet-coreml/Package.swift,
  Sources/ParakeetCoreMLServer/main.swift uses `AsrManager` and `UnifiedAsrManager`).
- No Apple Speech, SpeechAnalyzer, voice processing IO or AUSoundIsolation anywhere in the desktop app. (The iOS
  keyboard extension has `voiceProcessing = false` as a fixed choice, openwhispr-mobile/.../WebAudioCapture.swift:32.)

## 5. Language handling (Hindi, Hinglish)

- Hindi is listed for Whisper but not for Parakeet (src/config/languageRegistry.json:256-264). Its cleanup
  instruction: "If the user mixes Hindi and English (Hinglish), preserve that natural code-switching."
- PR #3154 known limit: "Hindi through Whisper base often comes back in Urdu script; a larger Whisper model does better."
- Sarvam AI (cloud, BYOK): models saaras:v4 and v3, modes codemix (default), transcribe, verbatim, translate,
  translit. Translit writes the speech in Latin script (src/utils/sarvam.js:6-38). Keyterms: up to 50, each at most
  64 characters, v4 only (sarvam.js:56-64). Realtime over wss://api.sarvam.ai/speech-to-text-realtime/ws
  (src/helpers/sarvamRealtimeStreaming.js:91-103). Merged in PR #3262.
- Wrong-script fragment filter: drops replies of 4 characters or fewer whose letters are in a script the user does
  not speak ("83% of which are four characters or fewer"), Hindi mapped to Devanagari plus Latin always allowed
  (src/helpers/meetingFragmentFilter.js:1-59).
- Issue #2628: dictionary words sent as a Whisper prompt made English speech come out in Polish; removing the
  dictionary fixed it. Vocabulary bias can flip language detection.
- Barge-in stop words include Devanagari "रुको, रुकिए, बस, ठहरो, नहीं" but no romanised forms (PR #3154,
  src/services/voice/voiceLines.ts:123-152).

## 6. Custom vocabulary and the assistant's own name

- The assistant's name is added to the custom dictionary automatically on rename and kept in sync
  (src/helpers/agentNameDictionary.js:19-31, src/utils/agentName.ts:9-30). Since #2182 the PR author calls this
  "now low value".
- Whisper: dictionary goes in `initialPrompt`. Decoder reads at most 223 prompt tokens and keeps the tail, so
  personal words go last; about 550 characters is what fits (src/utils/dictionaryPromptCap.js:42-54, 159-164).
- Prompt echo: Whisper sometimes recites the prompt on short or quiet audio. They detect a recital (a word looped 3+
  times, 3+ consecutive entries in prompt order, dangling separator) and retry without prompt and without VAD
  (src/helpers/localWhisperDictionary.js:76-161, src/utils/dictionaryEchoFilter.js:15-60). Issue #2474: the prompt
  made a dictation stop after a long pause with an invented final word.
- sherpa-onnx transducers: hotwords via `--decoding-method=modified_beam_search --hotwords-file --hotwords-score
  --modeling-unit=bpe --bpe-vocab` (src/helpers/parakeetWsServer.js:317-367). Score measured per model: "Orukeet
  fixed names at 2-3 on a short list, cut sentences at 4, and inserted names at 3 once the list reached ~270 words.
  ... Parakeet Unified ignored a bonus of 3 and collapsed at 8." Only Orukeet enabled at score 2; cap 100 hotwords
  (src/utils/sherpaHotwords.js:1-12). Issue #3117 showed bias matters: Whisper with the dictionary got a surname right,
  Orukeet and Cohere without it got it wrong.
- Cloud keyterm limits recorded: ElevenLabs 100 terms (billing jumps above 100), 50 chars, 5 words
  (src/utils/elevenLabsKeyterms.js); gpt-transcribe 900 keywords (src/utils/dictionaryKeywords.js).
- Auto-learn from user edits (src/utils/correctionLearner.js:151-191): word-level LCS diff between pasted text and the
  edited field; a substitution is learned when the new word has 3+ letters, is not a common word, under 50% of words
  changed, and edit distance / length at most 0.65 ("Shunade" -> "Sinead" = 0.57). Issue #2474's user had 28 of 29
  dictionary words from auto-learn, which then fed the prompt-echo bug.
- Open request #2490: spoken-form aliases per dictionary entry ("when you hear X, write Y"). Not built.
- Open request #3505: OCR the front window with Apple Vision at record start and use visible names as hints.

## 7. Noise suppression, echo cancellation, other apps' audio

- Meeting echo canceller, native/meeting-aec-helper (C++, WebRTC APM, separate process):
  - aec_processor.cc:16-46: input 24 kHz mono, processed at 48 kHz in 10 ms frames; `echo_canceller.enabled`,
    `enforce_high_pass_filtering`, high-pass filter on, noise suppression on at kModerate, transient suppression off,
    both gain controllers off, capture level adjustment off; `EchoCanceller3Factory` with default
    `EchoCanceller3Config`.
  - Reference = system audio from the Core Audio tap via `ProcessReverseStream`; mic via `ProcessStream`. No
    `set_stream_delay_ms` call anywhere: AEC3's own delay estimator is trusted.
  - Protocol: stdin frames `[1 byte stream type][uint32 LE length][PCM16]`, type 1 system, 2 mic; cleaned mic on
    stdout `[uint32 length][PCM16]`; JSON status on stderr (main.cc:17-175). Node side: src/helpers/meetingAecManager.js
    (start timeout 3 s, 24 kHz).
- Software echo-leak detector on top (src/helpers/meetingEchoLeakDetector.js:7-37, 118-172): normalised
  cross-correlation of each mic chunk against the last 6 s of system audio at lags 0-500 ms in 5 ms steps
  (120 samples), plus least-squares residual and explained-energy ratios. States clean, bleed, double talk. Thresholds:
  strong bleed corr 0.75 / residual 0.32 / explained 0.65; partial 0.6 / 0.45 / 0.5; high-corr 0.7; double talk 0.45.
  System-speaking tail 300 ms.
- Holdback policy (src/helpers/meetingMicHoldback.js:1-12): "a text match is the only condition that may drop a
  held-back segment. Audio-only echo evidence delays a segment, never discards it: field logs showed genuine local
  speech scoring correlations of 0.73-0.81 during double-talk, above every audio gate." Risky mic text waits 3 s
  (streaming) or 6 s (local) for the matching system transcript; late matches retract within 4 s; duplicate window
  6 s (src/helpers/ipcHandlers.js:11438-11445). Mic chunks wait for the reference: 320 ms for the macOS tap
  (ipcHandlers.js:12727-12736). Startup warm-up 1.5 s treats all mic text as risky.
- Media: optional "Pause media while dictating" (setting `pauseMediaOnDictation`, default off). macOS path uses the
  vendored mediaremote-adapter (BSD-3) loaded through `/usr/bin/perl`, "which is system-entitled to talk to" the
  private MediaRemote framework, so pause and resume know what was playing (src/helpers/mediaPlayer.js:176-213).
  Fallback posts a play/pause media key NSEvent (resources/macos-media-remote.swift). PR #778 (open) adds muting
  system output instead of pausing.
- Dictation cues: two-note chimes at gain 0.2; a fresh AudioContext gets a 60 ms lead-in after a Bluetooth A2DP to
  HFP route switch so the first note is not lost (src/utils/dictationCues.js:5-16).

## 8. Crosstalk and other people in the room

- Nothing for dictation. For meetings:
  - Voice fingerprints: 3D-Speaker CAM++ `3dspeaker_speech_campplus_sv_zh_en_16k-common_advanced.onnx`, 192-dim,
    28.2 MB, from the sherpa-onnx release (src/constants/speakerDetection.json). Silero VAD on onnxruntime for segments.
  - Calibrated values (src/helpers/liveSpeakerIdentifier.js:34-77): min segment 1.5 s, live ID needs 1.6 s and runs
    every 1 s, max embedding 8 s. Match a known voice at cosine 0.60 ("kept wrong profile matches near 2% while
    matching ~99% of segments to the right in-meeting voice"); merge two voices at 0.70; margin 0.03. "A voice drifts
    below 0.60 against its own earlier segments in 20% of segments"; a new voice is held as a candidate until 3
    segments totalling 8 s or one of 12 s, matched at 0.45, which cut splits to 2%.
  - Issue #3118 (open): in hybrid meetings every in-room voice is labelled "You" because the mic channel is not
    diarized once system audio is heard. Same limit Chirkut has: one mic, several people.

## 9. Latency

- Start the local recogniser server when recording starts so model load overlaps speech
  (src/helpers/localSpeechPrewarm.js). PR #2053 (open) does the same for Whisper.
- PR #3188 (open): decode finished stretches of a long recording while the user still speaks (cut 11-15 s in at a
  200 ms pause 15 dB below average). Tails under 2 s are decoded together with the stretch before them, because
  "decoded alone, a tail that short invents filler ('Mm.', 'Okay.') from room tone".
- PR #2349 results on an M5 Pro: stop talking to first sound p50 1.19 s / p90 2.10 s with Supertonic 3, fillers
  ("One moment.") pre-synthesized at session start, and TTS clips trimmed from 0.4-0.6 s leading silence to a 50 ms
  lead-in. Smart Turn turn-end p50 0.26 s.

## 10. Accuracy after recognition

- LLM cleanup prompt (src/locales/en/prompts.json `cleanupPrompt`): fix obvious transcription errors from context,
  keep proper nouns, then the custom dictionary appended as "use these exact spellings when they appear in the text".
- Cloud Whisper no-speech segment drop: `no_speech_prob > 0.6` and `avg_logprob <= -1.0` (src/helpers/noSpeechSegments.js).
- PR #1974 (open): quiet recordings (RMS under about -40 dB) made int8 Parakeet decode segments over about 12 s as
  empty. Fix: if RMS < 0.02 after the silence gate, apply one constant gain to target RMS 0.08 with peak cap 0.95, on
  the decode copy only. Trade-off stated: noise gets amplified too.

## 11. Barge-in rules from PR #3154 (unmerged)

- Words said over a reply: two or more words are a new request; one word is a backchannel unless it is a stop word;
  "uh-huh" and "mm-hmm" count as one sound (voiceLines.ts:121-171).
- Talking over a reply pauses it; it resumes if the speech transcribes to nothing; it is dropped only when real words
  arrive (PR #2349 body). If the reply was not yet heard and no tool ran, the new words are joined to the cut request
  and answered once (useVoiceCall.ts:735-754).
- Release gate still unchecked in both PRs: "Speakers and Bluetooth: check the assistant doesn't barge in on its own
  voice." So their Chromium-AEC approach is not proven on speakers either.

## Issues and PRs searched (gh, all states)

Queries: hindi, hinglish (no hits), multilingual, custom dictionary, vocabulary, accuracy, VAD, silence, echo, noise,
bluetooth, airpods, latency, microphone macos (no hits), hallucination, wake word, hands-free. The relevant ones:

- #2182 / #3615: wake word removed; fuzzy name matching caused "answered instead of typing" reports.
- #2349, #3154: local hands-free voice (Silero, Smart Turn v3.2, Supertonic, barge-in). Open. Numbers above.
- #3117: dictionary never reached sherpa-onnx models; with bias Whisper got a surname right, without it two models did not.
- #2490: request for spoken-form aliases on dictionary entries.
- #2628: dictionary prompt flipped English to Polish.
- #2474, #1454: prompt bias plus silence invents words or ends a dictation early.
- #2998: Silero VAD and isolated 5 s chunks doubled meeting word errors.
- #1458 / #1723: decoder thresholds cut hallucinated tails 2.25% to 0.06%.
- #1974: quiet-audio gain before Parakeet.
- #3118: in-room speakers all labelled "You".
- #778: mute system output while dictating (open).
- #3617: AirPods label matching and cue context recycled on device change.
- #1953: slow-waking microphones need 2.5 s, not 600 ms.
- #1055: forcing the language instead of auto made base Whisper correct and 2x faster.
- #896, #751, #2941: hands-free or always-listening dictation requests and an open continuous mode.
- #3505: OCR of the front window as recognition hints.

## Ranked: what OpenWhispr does that Chirkut does not, against our weak spots

1. Never drop on audio evidence alone; hold and confirm by text (crosstalk and echo). meetingMicHoldback.js:1-12 and
   the 0.73-0.81 double-talk correlation of genuine speech. When Chirkut adds a software echo check (plan item 2 or 3),
   use correlation only to delay or flag, and drop only on a text match with what Chirkut said.
2. Speaker-embedding gate with calibrated numbers (people talking in the room). CAM++ zh_en advanced, 28 MB, 192-dim;
   0.60 match, 0.45 while a voice is still a candidate, 1.5-1.6 s minimum speech. Gives our plan item 7 a starting
   point. Licence of the 3D-Speaker model not verified here.
3. Pause the Mac's own media during a conversation (competing audio). Apple voice processing cancels the engine's own
   playback; other apps' music from the same speakers is a separate source. mediaremote-adapter (BSD-3) via
   /usr/bin/perl pauses and resumes exactly what was playing. Unverified for macOS 27.
4. Turn-taking values measured in real use (crosstalk, end of turn): Smart Turn threshold 0.8 not 0.5, max silence
   1.2 s, Silero min speech 0.15 s so "Stop." survives echo cancellation, 30 s max turn because a TV or people nearby
   keep gaps short. Refines plan item 5.
5. Barge-in grammar (plan item 4): one word is a backchannel unless a stop word; two or more words are a request;
   pause, then resume if the words come back empty; join a request cut by a pause. Add romanised Hindi stop words
   ("ruko", "bas", "nahin", "chup") which their Devanagari-only list lacks.
6. Learn the name's misrecognitions automatically (the name). correctionLearner.js rules (edit distance ratio <= 0.65,
   3+ letters, skip common words, skip rewrites over 50%) could turn "user repeats the call after a miss" into a new
   learned phrase. The #2182 lesson argues for keeping that list exact, not fuzzy.
7. Constant gain for quiet input before recognition (distance). PR #1974: RMS < 0.02 raised to 0.08, peak cap 0.95,
   decode copy only. Relevant to the capture-session path (no AGC there) and the user's input level of 44. Apple's
   recogniser may normalise already; test on Hinglish clips first.
8. WebRTC AEC3 helper as the fallback canceller (plan item 2). BSD-3 WebRTC, AEC3 default config, HPF on, NS moderate,
   AGC off, 48 kHz internal, no delay hint. A worked, shipping reference design, built for meeting audio, not tested
   by them against an assistant's own TTS.
9. Hinglish in Latin letters: only a cloud answer (Sarvam saaras:v4 `translit` or `codemix` mode, 50 keyterms). Local
   options there are weak: Whisper base returns Urdu script for Hindi, Nemotron 3.5 streaming lists Hindi but its
   Hinglish quality is unmeasured. Cloud conflicts with keeping speech on the Mac.
10. Wrong-script fragment filter (crosstalk noise): drop replies of 4 characters or fewer in a script outside
    Latin plus Devanagari.

Cautions taken from their history:
- Vocabulary bias can flip language (#2628) and invent words on silence (#1454, #2474). Adding Hinglish words to
  `contextualStrings` needs an A/B on English sentences too.
- Trimming audio with a VAD before recognition doubled errors (#2998). Gate, do not trim.
- Hotword strength has a narrow safe band per model (score 2 fine, 4 cut sentences, 8 collapsed).
