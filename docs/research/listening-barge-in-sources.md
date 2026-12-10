# Barge-in on laptop speakers and far-field listening: research notes

Date: 2026-12-09. Target: native macOS app (Swift, macOS 26/27, Apple Silicon), on-device, closed-source commercial, Hindi/Hinglish + English.

Legend: [V] verified from a primary source (code, licence file, official doc, the issue/PR itself). [S] secondary source (blog, field report). [U] unverified or my inference. Commit SHAs for code reads: livekit/agents `19ca9c9`, pipecat-ai/pipecat `d11d5ea` (main, read 2026-12-09).

---

## 0. The one finding that matters most

Every framework below treats echo the same way: **echo cancellation is not done by the agent framework, it is done by the audio I/O layer** (browser WebRTC, phone, Apple VPIO, or a hardware DSP). When that layer is missing, every project falls back to the same three crutches: mute the mic while speaking, require a keyword, or require several words. You are on the crutches today. The real fix is getting an AEC with a correct reference signal into the capture path. Your app owns the TTS samples, so you have the perfect reference, which most web agents do not.

- Pipecat maintainers closed both self-interruption issues as "out of scope, the transport does AEC": [pipecat #188](https://github.com/pipecat-ai/pipecat/issues/188) (2024-05-30, closed 2025-01-06: "you may experience this issue with LocalAudioTransport but will not experience it with a transport using webrtc") and [pipecat #1771](https://github.com/pipecat-ai/pipecat/issues/1771) (closed 2026-03-26). [V]
- LiveKit [agents #315](https://github.com/livekit/agents/issues/315) "Agent speech output audio is interpreted as user speech" (opened 2024-05-22, laptop speakers above ~25-30% volume) is still open. Workarounds in the thread: mute mic during agent speech, make the first utterance non-interruptible. [V]
- RealtimeSTT author (KoljaB) in [RealtimeSTT #156](https://github.com/KoljaB/RealtimeSTT/issues/156) (2024-12-24): "Easy way: mute the mic when TTS is running ... Harder way: add echo cancellation. Haven't nailed this reliably yet." [V]
- The Gemini Live quickstart says it outright: "Use headphones. This script uses the system default audio input and output, which often won't include echo cancellation. So to prevent the model from interrupting itself it is important that you use headphones." ([cookbook quickstarts/Get_started_LiveAPI.py](https://github.com/google-gemini/cookbook/blob/main/quickstarts/Get_started_LiveAPI.py)) [V]
- Moshi README: the Python and Rust CLIs do "not perform any echo cancellation"; the web UI is recommended because the browser adds it ([kyutai-labs/moshi README](https://github.com/kyutai-labs/moshi)). [V]

---

## 1. Framework by framework

### LiveKit Agents (Apache-2.0) [V]
Code: [livekit-agents/livekit/agents/voice/turn.py](https://github.com/livekit/agents/blob/main/livekit-agents/livekit/agents/voice/turn.py). Interruption defaults (`interruption` options, formerly flat `AgentSession` kwargs):

| option | default | meaning |
|---|---|---|
| `min_duration` | 0.5 s | user speech needed before it counts as an interruption |
| `min_words` | 0 | words (needs STT) before it counts; 0 = off |
| `resume_false_interruption` | True | pause, then resume the agent if the interruption turns out false |
| `false_interruption_timeout` | 2.0 s | silence with no transcript after an interruption before it is declared false (the [resume example](https://github.com/livekit/agents/blob/main/examples/voice_agents/resume_interrupted_agent.py) uses 1.0 s) |
| `discard_audio_if_uninterruptible` | True | drop user audio captured while speech is non-interruptible |
| `backchannel_boundary` | (1.0, 1.0) s | cooldown around speech the adaptive model calls a backchannel |
| `mode` | "adaptive" on LiveKit Cloud, else "vad" | |
| endpointing `min_delay` / `max_delay` | 0.5 s / 3.0 s | silence before end of turn (with a turn detector the wait can extend to max) |

Key mechanism: with `resume_false_interruption`, the agent **pauses** audio at interruption onset instead of killing it, and resumes if no transcript arrives inside the timeout. Docs: [turn-handling options](https://docs.livekit.io/reference/agents/turn-handling-options/), [tuning](https://docs.livekit.io/agents/logic/turns/tuning/). Audio output must support pause, otherwise the feature is ignored ([forum](https://community.livekit.io/t/warning-resume-false-interruption-is-enabled-but-audio-output-does-not-support-pause/120)).

Adaptive interruption handling ([docs](https://docs.livekit.io/agents/logic/turns/adaptive-interruption-handling/)): an acoustic model that separates barge-in from backchannel ("uh-huh", "okay"). Runs only on LiveKit Cloud inference; no local option documented. Not usable for an on-device app.

Turn detector model: licence is the **LiveKit Model License** ([HF LICENSE](https://huggingface.co/livekit/turn-detector/blob/main/LICENSE)): "you can only use them together with the LiveKit Agents framework. You cannot use the LiveKit models on a standalone basis or with any other frameworks." Ideas only for you. [V]

Echo issues and fixes:
- [#315](https://github.com/livekit/agents/issues/315) (open since 2024-05-22): see above.
- [#3758](https://github.com/livekit/agents/issues/3758) (2025-10-30, closed 2025-11-10) "Mobile Echo Issue". Maintainer explanation (2025-10-31): AEC must first buffer speaker audio as reference, so **the first few hundred ms of the first utterance leak** ("no matter if it is software or hardware AEC, it will take a short time to stabilize"). Proposed fix: play 1-2 s of silence or a short tone at session start. Second cause: **AGC before AEC** makes the echo path nonlinear and leaves residual echo; disable AGC (`googAutoGainControl: false`). Also: keep one output route and keep it warm. Suggested `min_interruption_words` as a filter.
- [PR #7800](https://github.com/livekit/agents/pull/7800) (open, 2026-10-14) "experimental adaptive echo cancellation": server-side WebRTC AEC3 with **delay alignment first**. File `livekit-agents/livekit/agents/voice/room_io/_echo_cancellation.py`: GCC-PHAT cross-correlation at 8 kHz over a 600 ms window, search up to 2.5 s, band 250-3400 Hz, accept a delay only when three estimates agree within 30 ms (quality >= 10, ambiguity >= 1.4), then feed the time-shifted reference to `AudioProcessingModule(echo_cancellation=True)` with `set_stream_delay_ms(0)`. Capture passes through untouched until alignment locks. This is the cleanest public recipe for "software AEC with our own reference".

LiveKit Swift SDK (Apache-2.0, [client-sdk-swift](https://github.com/livekit/client-sdk-swift)): [Docs/audio.md](https://github.com/livekit/client-sdk-swift/blob/main/Docs/audio.md) shows per-effect modes `.automatic` (Apple VPIO, fall back to WebRTC software), `.platform`, `.software` (WebRTC APM). So a shipping Swift SDK runs WebRTC software AEC on macOS when VPIO is unavailable. Regression history: [client-sdk-swift #916](https://github.com/livekit/client-sdk-swift/issues/916) (2026-02-13) AEC broke in 2.12.0, agent heard itself, fixed in 2.12.1 by reverting a WebRTC patch; later commenters still report echo for the first 2-3 rounds after engine start (convergence again). Whether its WebRTC APM can be driven with a local TTS reference without a LiveKit room: [U].

### Pipecat (BSD-2-Clause) [V]
- VAD defaults ([src/pipecat/audio/vad/vad_analyzer.py](https://github.com/pipecat-ai/pipecat/blob/main/src/pipecat/audio/vad/vad_analyzer.py)): `confidence 0.7`, `start_secs 0.2`, `stop_secs 0.2`, `min_volume 0.6`. `stop_secs` is short because Smart Turn makes the end-of-turn decision.
- Interruption by word count: `MinWordsUserTurnStartStrategy(min_words, use_interim=True)` ([file](https://github.com/pipecat-ai/pipecat/blob/main/src/pipecat/turns/user_start/min_words_user_turn_start_strategy.py)). While the bot speaks it needs `min_words`; when the bot is silent, 1 word suffices. Docs example uses `min_words=3` ("ignores a one-word 'okay'"), [interruption strategies](https://docs.pipecat.ai/server/utilities/interruption-strategies).
- Mute strategies (`src/pipecat/turns/user_mute/`): `always`, `first_speech`, `mute_until_first_bot_complete`, `function_call`. "Mute until first bot utterance completes" is their answer to the AEC warm-up problem.
- Filters (`src/pipecat/audio/filters/`): `rnnoise_filter.py` (via pyrnnoise), Krisp VIVA, Koala (Picovoice, proprietary), ai-coustics.
- Transcript-level echo removal: [PR #6572](https://github.com/pipecat-ai/pipecat/pull/6572) (merged 2026-11-06, supersedes [#6547](https://github.com/pipecat-ai/pipecat/pull/6547)) sends the bot's TTS text with word timestamps to the STT vendor (Soniox "agent text input"), which removes the bot's own words from the transcript. Same idea you can do locally: you know what you are saying and when.
- Smart Turn ([pipecat-ai/smart-turn](https://github.com/pipecat-ai/smart-turn), BSD-2-Clause code, weights `bsd-2-clause` on [HF](https://huggingface.co/pipecat-ai/smart-turn-v3)): v3.2, Whisper-Tiny encoder + linear head, ~8M params, int8 CPU build 8 MB, **23 languages including Hindi and Marathi**, 16 kHz mono, up to 8 s of audio, run after VAD detects silence, "as little as 10ms on some CPUs". Audio-only, so it works on Hinglish without a text model. Best permissive fit for you.

### Vocode (MIT, maintenance mode: last push 2024-11-15) [V]
`interrupt_sensitivity` low (default) / high ([conversation-mechanics.mdx](https://github.com/vocodedev/vocode-core/blob/main/docs/open-source/conversation-mechanics.mdx)). Low: an utterance of **<= 3 words** that fully matches a backchannel regex list (`m+-?hm+`, `oh+`, `ah+`, `um+`, `uh+`, `yes`, `sure`, ...) is ignored and buffered into the transcript later ([streaming_conversation.py](https://github.com/vocodedev/vocode-core/blob/main/vocode/streaming/streaming_conversation.py), `LOW_INTERRUPT_SENSITIVITY_BACKCHANNEL_UTTERANCE_LENGTH_THRESHOLD = 3`). No AEC; relies on telephony.

### RealtimeSTT / RealtimeTTS (both Apache-2.0 code; engines keep own licences) [V]
Defaults in `RealtimeSTT/audio_recorder.py`: `silero_sensitivity 0.4`, `webrtc_sensitivity 3`, `post_speech_silence_duration 0.6`, `min_length_of_recording 0.5`, `pre_recording_buffer_duration 1.0`. Two-stage VAD: cheap WebRTC VAD gates expensive Silero. No AEC; author recommends muting during TTS (#156 above).

### Home Assistant Assist / Wyoming [V/S]
- [wyoming-satellite](https://github.com/rhasspy/wyoming-satellite) (MIT, **archived**): software NS + AGC via `webrtc-noise-gain` (`--mic-auto-gain 5 --mic-noise-suppression 2`), no AEC.
- Voice Preview Edition hardware: XMOS XU316 DSP does "echo cancellation, stationary noise removal, auto gain control" ([HA blog 2024-12-19](https://home-assistant.io/blog/2024/12/19/voice-Preview-edition-the-era-of-open-voice)). A community firmware developer reports the stock state machine keeps STT off during TTS, with only a "Stop" wake word able to interrupt ([forum](https://community.home-assistant.io/t/help-needed-xmos-xu316-aec-not-working-on-voice-preview-edition-vpe/975285)). [S]

### OVOS / Mycroft (ovos-dinkum-listener, Apache-2.0) [V]
[docs/service.md](https://github.com/OpenVoiceOS/ovos-dinkum-listener/blob/dev/docs/service.md): `listener.mute_during_output: true` mutes the mic during TTS; `listener.fake_barge_in: true` lowers speaker volume to `barge_in_volume` (default 30%) when recording begins, "This simulates hardware echo cancellation for systems without it." Wake word is the barge-in trigger. Essentially your current design.

### whisper.cpp talk-llama (MIT) [V]
[examples/talk-llama/talk-llama.cpp](https://github.com/ggml-org/whisper.cpp/blob/master/examples/talk-llama/talk-llama.cpp): half-duplex. Simple energy VAD (`vad_thold 0.6`, `freq_thold 100 Hz` high-pass), TTS runs via a blocking external command, then `audio.clear()` throws away everything captured while speaking. No barge-in.

### Moshi (code MIT/Apache-2.0, weights CC-BY 4.0) [V]
Full duplex: models user and its own stream jointly, 160 ms theoretical / ~200 ms practical latency on an L4 GPU. Still needs AEC on speakers (CLI has none). 7B; English only. Not a fit for on-device Hindi; Kyutai's own [unmute](https://github.com/kyutai-labs/unmute) (MIT) is a cascaded pipeline.

### OpenAI Realtime [V]
From the SDK types ([realtime_audio_input_turn_detection.py](https://github.com/openai/openai-python/blob/main/src/openai/types/realtime/realtime_audio_input_turn_detection.py)): `server_vad` threshold default 0.5, `prefix_padding_ms` 300, `silence_duration_ms` 500; `semantic_vad` eagerness low/medium/high with max timeouts 8 s / 4 s / 2 s (auto = medium); `interrupt_response` cancels the response on VAD start. `noise_reduction.type` = `near_field` (headsets) or `far_field` ("laptop or conference room microphones"), applied before VAD. No server-side AEC is documented; WebRTC clients rely on the browser.

### Gemini Live [V]
[Live API capabilities](https://aistudio.google.com/docs/live-api/capabilities): `automaticActivityDetection` with start/end sensitivity, `prefixPaddingMs`, `silenceDurationMs` (recommended 500-800 ms, server default ~800 ms). On interruption "the ongoing generation is canceled and discarded"; client must flush playback. Manual mode: client sends `activityStart`/`activityEnd`, use >= 500 ms end silence. Quickstart: use headphones (above).

### VAD licences
| VAD | licence | use for you |
|---|---|---|
| Silero VAD | MIT [V] ([repo](https://github.com/snakers4/silero-vad)); CoreML Swift build in [FluidAudio](https://github.com/FluidInference/FluidAudio) (Apache-2.0) [V] | yes |
| WebRTC VAD | BSD-3 (WebRTC); py-webrtcvad wrapper has no SPDX tag on GitHub | yes (C code from WebRTC) |
| TEN VAD | "Apache 2.0 **with additional conditions**": may not be deployed "in a way that competes with Agora's offerings", derivative works stay under the same licence ([LICENSE](https://github.com/TEN-framework/ten-vad/blob/main/LICENSE)) [V] | avoid (not plain permissive) |
| Picovoice Cobra | repo Apache-2.0 but the engine needs a Picovoice Console AccessKey ([README](https://github.com/Picovoice/cobra)) [V] | proprietary, avoid |
| Apple SpeechDetector (Speech framework) | platform API | per one research note it only gates transcription and its results stay empty, so no usable end-of-utterance signal ([hermes-client #160](https://github.com/maxence-vps/hermes-client/issues/160)) [S] |

---

## 2. Echo cancellation from Swift on macOS

### 2a. Apple Voice Processing I/O (VPIO), what is known
Primary sources:
- WWDC19 session 510 "What's new in AVAudioEngine": voice processing mode, mainly for echo cancellation; cannot be enabled dynamically, engine must be stopped. [V via transcript summary]
- WWDC23 session 10235 "What's new in voice processing" ([video](https://developer.apple.com/videos/play/wwdc2023/10235/)): VPIO does echo cancellation, noise suppression, AGC. "All the audio streams other than the voice audio stream from your app are considered as 'other audio' ... your voice audio gets mixed in with other audio before getting played to the output device." Other-audio ducking API (macOS 14+): `AVAudioVoiceProcessingOtherAudioDuckingConfiguration(enableAdvancedDucking:duckingLevel:)` with levels default 0 / min 10 / mid 20 / max 30, set on `inputNode.voiceProcessingOtherAudioDuckingConfiguration`; advanced ducking is off by default. Muted talker detection `setMutedSpeechActivityEventListener` (needs `isVoiceProcessingInputMuted`). HAL-level `kAudioDevicePropertyVoiceActivityDetectionEnable/State` gives VAD on echo-cancelled input (macOS only). [V]
- [setVoiceProcessingEnabled docs](https://developer.apple.com/documentation/avfaudio/avaudioionode/setvoiceprocessingenabled(_:)): enabling on one I/O node enables it on the other; requires device rendering (not manual rendering). [S via skill doc and hermes-client note]

Rules collected from shipping code and field reports:
1. **One engine for mic and playback.** The echo reference is what your app renders through the VPIO output. TTS must go through an `AVAudioPlayerNode` in the same engine. `AVSpeechSynthesizer.speak` and other processes (e.g. `say`) are "other audio": they get ducked, not cancelled ([hermes-client #160 summary](https://github.com/maxence-vps/hermes-client/issues/160), WWDC23 definition above). [S + V]
2. **Build the playback graph before enabling VP**, then enable VP with the engine stopped, then install the tap, then prepare/start. Reverse order "silently breaks AEC" ([field report, 2026-04-22](https://barock.dev/2026/04/22/why-your-ios-voice-agent-still-hears-itself), iOS). [S]
3. **Mic and speaker must be the same device pair.** VPIO builds a private aggregate device; mismatched pairs (AirPods mic + MacBook speakers) fail with `AUVPAggregate ... client-side input and output formats do not match (err=-10875)` ([forum 772006](https://developer.apple.com/forums/thread/772006), Jan 2025, DTS asked for a test project, no fix; [forum 810129](https://developer.apple.com/forums/thread/810129), Dec 2025, no replies). [V]
4. **Multichannel output breaks it.** On M1 Pro/Max MacBook Pros with Spatial Audio, the built-in speakers report 6 channels (5.1); VPIO init fails with -10875 and blocked capture ~2 s per attempt; that team replaced VPIO with RNNoise ([field report, May 2026](https://www.forasoft.com/ship-log/spatial-audio-vpio)). [S]
5. **VP input can be multichannel.** One app fixed "voice mode hears nothing" by giving the analyser **channel 0** of the VP tap ([alexec/Agents #2419](https://github.com/alexec/Agents/issues/2419), closed by #2423, 2026-10-23). [V for the issue, cause partly hypothesised there]
6. **Convergence leak at start.** First few hundred ms of the first utterance leak through any AEC ([Apple forum 829771](https://developer.apple.com/forums/thread/829771), June 2026; LiveKit #3758; client-sdk-swift #916). Fix: warm the route with silence or a chime, or do not allow interruption during the first ~1-2 s. [V]
7. **Residual echo after playback ends.** Echo-risk window after the last TTS sample: output latency 10-60 ms + room tail 100-300 ms + adaptation residual; that author settled on an 800 ms post-drain gate (300 ms leaked) ([field report](https://barock.dev/2026/04/22/why-your-ios-voice-agent-still-hears-itself)). [S]
8. **Route changes.** After switching output (AirPods to built-in speaker), VP "faulted its downlink" and the output never cycled; fix was a watchdog on output render time (rebuild if no movement for 1.5 s, max 3 times) and catching the ObjC exception from `play()` ([jarvis-voice-ai PR #144](https://github.com/Larryfix71566/jarvis-voice-ai/pull/144), 2026-10-01). [V]
9. **Do not combine with `.measurement`-style raw capture** or a parallel capture session on the same mic. [U: no primary source; your scratchpad test `both.swift` runs AVCaptureSession and a VP engine on the same mic at once, which no reference setup does]

### 2b. "failed to run downlink DSP": what the evidence says
No Apple documentation or Apple reply found. Every public occurrence:
| source | setup | outcome |
|---|---|---|
| [kikoe PR #120](https://github.com/mattpatterson94/kikoe/pull/120), commit b09cc92, 2026-11-23, macOS 26 | VP on an **input-only** AVAudioEngine; "faults every render cycle ... even with the main mixer connected to the output node" | gave up, VP off on Mac |
| [local-transcriber v0.16](https://github.com/teconomix/local-transcriber/releases/tag/v0.16), 27 Nov | ~94 errors per second with VP on; "echo cancellation was effectively off" | release says AEC "works again"; code change not described |
| [jarvis-voice-ai PR #144](https://github.com/Larryfix71566/jarvis-voice-ai/pull/144), 2026-09-30 | "VoiceProcessor failed to run downlink DSP (state fault)" after output device switch and engine rebuild | output watchdog + rebuild |

Reading: "downlink" in VPIO terms is the playback/reference path (uplink = mic). [U: naming inference, consistent with the `ulout`/`dlout` log keys quoted in alexec #2419.] The fault appears when the downlink is not being rendered in a state VPIO expects: no real playback graph in the same engine, a playback engine separate from the capture engine, a changed output device, or a non-stereo output. Your setup has all of the first two (input-only VP engine in `aec.swift`; TTS in another engine or via `say`) plus a parallel AVCaptureSession. **Hypothesis to test first [U]:** one AVAudioEngine; `engine.attach(player)`; `engine.connect(player, to: engine.mainMixerNode, format: ttsFormat)` (touching `mainMixerNode` instantiates the output node); `try engine.inputNode.setVoiceProcessingEnabled(true)` while stopped; check `engine.outputNode.isVoiceProcessingEnabled == true`; tap `inputNode` with its own `outputFormat(forBus: 0)` and read channel 0; `prepare(); start()`; keep the player scheduled with silence when idle so the downlink always runs; stop the separate AVCaptureSession on that mic; built-in mic + built-in speakers only; listen for `AVAudioEngineConfigurationChange` and rebuild. If this still logs the fault on macOS 27.3, file Feedback with a minimal project (DTS asked for exactly that in forum 772006) and go to 2c.

### 2c. Software AEC you can ship (permissive)
You own the TTS PCM, so you can feed a sample-exact reference. The hard part is the **delay between your render timestamp and when the echo shows up at the mic** (output latency + buffer + acoustic path). Estimate it (GCC-PHAT like LiveKit PR #7800) or use the playback node's render timestamps.

| option | licence | Swift path | notes |
|---|---|---|---|
| WebRTC APM / AEC3, [freedesktop webrtc-audio-processing](https://gitlab.freedesktop.org/pulseaudio/webrtc-audio-processing) v2.1 (2025-01-22, WebRTC M131) | BSD-3 (Google) [V] | build with meson to a static lib/xcframework, C++ shim, call from Swift | README says Linux-packaging oriented; needs abseil. Includes AEC3, NS, AGC2, HPF. Rust bindings [tonarino/webrtc-audio-processing](https://github.com/tonarino/webrtc-audio-processing) (BSD-3) build it on macOS. Industry default. |
| WebRTC via LiveKit's [webrtc-xcframework](https://github.com/livekit/webrtc-xcframework) (MIT packaging, WebRTC BSD-3) | permissive [V] | prebuilt xcframework, used by LiveKit Swift SDK `.software` mode | standalone use of its APM with a local reference: [U] |
| [FluidAudio LocalVQE](https://github.com/FluidInference/FluidAudio/blob/main/Documentation/Enhancement/LocalVQE.md) (wraps [localai-org/LocalVQE](https://github.com/localai-org/LocalVQE)) | Apache-2.0 code and HF weights [V]; trained on Microsoft DNS (CC BY 4.0) + AEC Challenge data (data licence of the AEC set: [U]) | native Swift, CoreML, `LocalVqeManager(config: .init(chunk: .realtime16ms))`, `stream.enhance(mic:reference:)` | neural joint AEC + NS + dereverb, 16 kHz, 4.8M params, 1.2 ms per 16 ms hop on M5 Pro CPU; has soft delay estimation built in. **Beta**, "not yet exercised inside production call pipelines". Fastest experiment for you. |
| SpeexDSP `speex_echo` | BSD-style (Xiph COPYING) [V] | small C library | older NLMS-type canceller; weaker on nonlinear laptop speakers at high volume [U: from general knowledge, not measured] |
| AEC3 extracted ([EitanWong/AEC3](https://github.com/EitanWong/AEC3)) | **no licence file on the repo** [V] | | ideas only; use upstream WebRTC instead |

AGC: put any gain stage **after** AEC, never before (LiveKit #3758 maintainer).

---

## 3. Distance and noise

- **Built-in mic array is not exposed raw.** Apple says MacBook Pro/Air have a three-mic array ([Apple guide](https://support.apple.com/guide/macbook-pro/aside/apd8a8f14de5/mac)); users and developers report Core Audio shows the built-in mic as 1 input channel ([forum 763325](https://developer.apple.com/forums/thread/763325), [Apple Community 251401935](https://discussions.apple.com/thread/251401935)). So app-side beamforming is not possible; Apple's beamforming happens below the API. [V for the reports; that Apple beamforms internally: U]
- **Mic modes** (`AVCaptureDevice.MicrophoneMode`: standard, wideSpectrum, voiceIsolation; macOS 12+): "Mic mode is, by design, entirely under the user's control. There is no API to directly set it" (Apple engineer, [forum 829792](https://developer.apple.com/forums/thread/829792), June 2026). Read `AVCaptureDevice.activeMicrophoneMode`, prompt with `AVCaptureDevice.showSystemUserInterface(.microphoneModes)`. Whether mic modes apply to an app that does not use VPIO: [U].
- **AUSoundIsolation** (`kAudioUnitSubType_AUSoundIsolation`, 'vois', macOS 13+): the same Apple engineer recommends it as "a public Audio Unit that performs on-device voice isolation ... independently of the system mic mode". Can sit in your AVAudioEngine graph after AEC. Parameters/quality on Hindi: [U], test it.
- **RNNoise** ([xiph/rnnoise](https://github.com/xiph/rnnoise), BSD-3) [V]: ~25 C files, ~1% of one core in that field report; noise only, no echo.
- **DeepFilterNet** ([Rikorose/DeepFilterNet](https://github.com/Rikorose/DeepFilterNet), dual MIT / Apache-2.0 files) [V]: stronger, Rust `libDF` with C API; one developer found v3 "sometimes a bit ambitious with trimming out noise and removes some of the voice" (forum 829792). [S]
- **Does Apple SpeechAnalyzer benefit?** No Apple statement found [U]. Research says single-channel enhancement often **hurts** ASR because of processing artifacts, while residual noise matters little: Iwamoto et al., "How Bad Are Artifacts?", Interspeech 2022, [arXiv 2201.06685](https://arxiv.org/abs/2201.06685). Practical rule: use enhancement for the **VAD/barge-in decision path**, and A/B the STT path (raw vs VPIO vs AUSoundIsolation vs RNNoise) on recorded Hinglish clips by WER before enabling it for STT.
- **AGC**: VPIO includes it. If you do your own, normalise after AEC with a slow gain (target around -26 to -20 dBFS speech, cap +20 dB) [U: typical values, not from a cited project]. Wyoming uses WebRTC AGC level 5 dBFS target via `--mic-auto-gain 5`. [V flag; semantics per webrtc-noise-gain: U]

---

## 4. Papers 2023-2026 (practical findings)

- **Moshi** (Défossez et al., Kyutai, [arXiv 2410.00037](https://arxiv.org/abs/2410.00037), 2024): one model streams user and own audio in parallel; 160-200 ms latency. Lesson: full duplex removes turn logic but still needs AEC on speakers and a GPU-class model.
- **Full-Duplex-Bench** (Lin et al., [arXiv 2503.04721](https://arxiv.org/abs/2503.04721), ASRU 2025): measures pause handling, backchannel, smooth turn-taking, user interruption. End-to-end models over-take: Moshi takeover rate on pauses 0.985 and on backchannels 1.000; Freeze-Omni (explicit listen/speak state module) 0.642 / 0.636; Gemini Live best at 0.255 / 0.091 but ~1.2-1.3 s response latency. Lesson: an explicit state machine with a turn classifier beats raw duplex on false takeovers.
- **LSLM, "Language Model Can Listen While Speaking"** (Ma et al., [arXiv 2408.02622](https://arxiv.org/abs/2408.02622), AAAI 2025): adds an interruption token and a listening channel; robust to noise in command-based interruption, weaker for open-vocabulary interruptions by unseen speakers. Lesson: command-word barge-in (your current name trigger) is the easy, robust case.
- **Duplex Conversation** (Lin et al., [arXiv 2205.15060](https://arxiv.org/abs/2205.15060), 2022, baseline reference): frames barge-in as binary "does the user want to take the floor", with false barge-ins from backchannels and noise as separate classes.
- **FireRedChat** ([arXiv 2509.06502](https://arxiv.org/abs/2509.06502), Sept 2025): streaming **personalized VAD** (target-speaker) suppresses false barge-ins from noise and other speakers; semantic end-of-turn detector improves stop decisions; reports barge-in success latency and false barge-in rate.
- **TurnBench** (Jiang et al., [arXiv 2608.25218](https://arxiv.org/abs/2608.25218), SLT 2026): 14 systems; interruption false positives concentrate in backchannel-dense conversation styles; humans start a median 151 ms before the turn ends; no system matches that without excess false positives. Lesson: tune for your conversation style, expect backchannels to be the main false-trigger source.
- **Full-duplex survey** (Lu et al., [arXiv 2606.19453](https://arxiv.org/abs/2606.19453), June 2026): IDLE/LISTEN/SPEAK/WAIT/DUAL decision state machine; observed behaviour is limited by training data more than architecture.
- **VAP turn-taking / backchannel prediction** (Inoue, Ekstedt, Skantze et al.: multilingual VAP [LREC-COLING 2024](https://aclanthology.org/2024.lrec-main.1036); real-time backchannel prediction [arXiv 2410.15929](https://arxiv.org/abs/2410.15929)): small audio-only models predict who speaks next frame by frame and backchannel timing; English/Mandarin/Japanese only, no Hindi.
- **Speech enhancement vs ASR** (Iwamoto et al., [arXiv 2201.06685](https://arxiv.org/abs/2201.06685), 2022): artifacts, not leftover noise, drive ASR errors. Do not stack aggressive denoisers in front of SpeechAnalyzer without measuring.

---

## 5. Recommended architecture for your app, ranked by impact vs effort

State machine (per the survey): LISTEN / SPEAK / PAUSED_FOR_POSSIBLE_BARGE_IN / RESUME.

1. **Get VPIO working in a single engine (highest impact, low-medium effort).** Steps in 2b. Same device pair only; on any non-built-in or multichannel output, fall back to step 3/5 gating. Rebuild on configuration change with an output-render watchdog (1.5 s, 3 tries, per jarvis PR #144). Never run a parallel AVCaptureSession on that mic. Set ducking to `.min` with advanced ducking off so other apps keep playing. Read channel 0.
2. **Transcript echo filter (high impact, low effort, works with or without AEC).** Keep the last ~10 s of TTS text with word times. Drop STT words during SPEAK and for 800 ms after that fuzzy-match recently spoken TTS words (normalise Devanagari and romanised Hindi to one form before matching). Same idea as Pipecat PR #6572 / Soniox agent text, done locally.
3. **Barge-in gate (high impact, low effort).** During SPEAK, accept a barge-in only when: echo-cleaned VAD speech >= **0.5 s** (LiveKit default) AND >= **2-3 non-echo words** (Pipecat example 3; Vocode treats <= 3-word backchannels as non-interrupting) OR the assistant's name / a stop word ("ruko", "stop", "bas", "wait") at any length. On VAD onset, **duck or pause** TTS immediately (do not cancel); confirm on words; if no qualifying transcript within **1.0-2.0 s** (LiveKit `false_interruption_timeout` example 1.0, default 2.0) resume from the paused position. Treat a short match to a backchannel list ("haan", "achha", "theek hai", "hmm", "okay", "right", "yes") as non-interrupting.
4. **AEC warm-up and tail (medium impact, trivial effort).** Start the engine and render 1-2 s of silence (or a soft chime) before the first spoken reply; keep name-only barge-in for the first 1.5 s of each session. Keep the mic gated for 300-800 ms after the last TTS sample drains (800 ms in the iOS field report; lower it once AEC is confirmed).
5. **Software AEC fallback when VPIO is unavailable (high impact, medium-high effort).** First try FluidAudio LocalVQE streaming 16 ms (Apache-2.0, Swift, beta) with your TTS PCM as reference; second, WebRTC AEC3 (BSD-3) built from freedesktop webrtc-audio-processing 2.1. Align delay with GCC-PHAT as in LiveKit PR #7800 (8 kHz, 600 ms window, 250-3400 Hz, three agreeing estimates within 30 ms) or from player render timestamps. Gate barge-in on measured echo return loss: if mic energy during SPEAK tracks reference energy (ERLE below ~10 dB [U: threshold is my estimate]), fall back to name-only.
6. **End of turn (medium impact, low effort).** Silero VAD (MIT, CoreML via FluidAudio) with ~0.2 s stop, then Smart Turn v3.2 (BSD-2, Hindi supported, 8 MB int8) on up to 8 s of turn audio; hard fallback 0.5-0.8 s silence (OpenAI 500 ms default, Gemini 500-800 ms), max wait 3 s (LiveKit). Do not use LiveKit's turn detector (licence), TEN VAD (non-compete clause), Cobra (proprietary).
7. **Far-field (medium impact, measure first).** Use VPIO NS/AGC if step 1 works; otherwise AUSoundIsolation or RNNoise on the **VAD path**; A/B the STT path by WER on recorded Hinglish at 1 m and 3 m. Offer a one-tap prompt to Voice Isolation via `showSystemUserInterface(.microphoneModes)`. Software AGC after AEC only.
8. **Target-speaker gating (medium impact, medium effort, later).** Speaker embedding of the enrolled user (FluidAudio diarization/embeddings, Apache-2.0) to reject TV and other people, as FireRedChat's pVAD does.

Parameters table (what real projects ship):
| parameter | value | source |
|---|---|---|
| min interruption duration | 0.5 s | LiveKit `turn.py` default |
| min interruption words | 0 default; 1-3 in practice; Pipecat example 3 | LiveKit, Pipecat docs, LiveKit #3758 |
| false interruption timeout | 2.0 s default, 1.0 s example | LiveKit |
| resume after false interruption | on (pause, do not stop) | LiveKit |
| backchannel word cap | <= 3 words + regex list | Vocode |
| VAD confidence / start / stop | 0.7 / 0.2 s / 0.2 s (+ Smart Turn) | Pipecat |
| Silero sensitivity / post-speech silence / min recording | 0.4 / 0.6 s / 0.5 s | RealtimeSTT |
| server VAD threshold / prefix / silence | 0.5 / 300 ms / 500 ms | OpenAI SDK types |
| semantic VAD max wait | 8 / 4 / 2 s (low/med/high) | OpenAI SDK types |
| end-of-turn silence | 500-800 ms (server default ~800) | Gemini Live docs |
| endpointing min / max delay | 0.5 s / 3.0 s | LiveKit |
| post-TTS mic gate | 800 ms (300 ms leaked) | iOS VPIO field report |
| AEC warm-up | 1-2 s silence before first speech | LiveKit #3758 maintainer |
| fake barge-in volume | 30% | OVOS |

## Not verified from a primary source
- Cause of "failed to run downlink DSP" (no Apple statement; the single-engine hypothesis is mine).
- Whether macOS mic modes apply only to VPIO users.
- Whether Apple beamforms the MacBook array below the API.
- Whether LiveKit's webrtc-xcframework APM can be used standalone with a local reference.
- Licence of the Microsoft AEC Challenge data used to fine-tune LocalVQE.
- SpeexDSP quality relative to AEC3 on laptop speakers.
- ERLE fallback threshold and AGC target values (my estimates).
- Whether SpeechAnalyzer/DictationTranscriber accuracy improves or degrades with VPIO, AUSoundIsolation, RNNoise.
