# Clicky (farzaa/clicky): voice pipeline read against Chirkut (2026-12-09)

Source: https://github.com/farzaa/clicky, cloned to
/private/tmp/claude-501/s/413728079124/scratchpad/refs/clicky at commit
e71105ce091d71dff4d89cf5d8d37ea1df460961 (2026-10-28). Not built or run.

## Licence and what it is

LICENSE, verbatim header: "MIT License / Copyright (c) 2026 Farza". Standard MIT text. Code may be
copied with the notice kept. README repeats "Go crazy with this repo!! It's an MIT license."

README: "an AI teacher that lives as a buddy next to your cursor. It can see your screen, talk to you,
and even point at stuff." The open repo is frozen; the author says new work (HeyClicky for Mac and
Windows) is private. Deployment target macOS 14.2 (project.pbxproj:339). Not sandboxed
(leanring-buddy.entitlements). The project folder is literally named `leanring-buddy`.

## Verdict on the voice code

Thin. About 1,900 lines touch audio, and almost all of it is plumbing around cloud services. There is
no wake word, no VAD, no endpointing of its own, no echo handling, no voice processing, no barge-in by
voice. Push-to-talk is the whole design: the microphone runs only while ctrl+option is held, and the
reply plays only after the microphone is stopped. That sidesteps echo entirely.

**Question 5 answer: No.** Clicky never enables Apple voice processing. A grep for
`VoiceProcessing`, `setVoiceProcessingEnabled`, `isVoiceProcessing`, `AVAudioSession`, "echo" across
all Swift and TS finds nothing audio-related. No PR or issue in 109 PRs and 47 issues mentions echo
cancellation or voice processing (`gh search` for "echo", "voice processing", "barge", "wake word":
no audio hits). Nothing here helps the "failed to run downlink DSP" experiment.

## Pipeline, file by file

### Activation: push-to-talk via CGEvent tap
- leanring-buddy/GlobalPushToTalkShortcutMonitor.swift:57-63 `CGEvent.tapCreate(tap: .cgSessionEventTap,
  place: .headInsertEventTap, options: .listenOnly, ...)` for `.flagsChanged/.keyDown/.keyUp` (37).
  Needs Accessibility / Input Monitoring.
- :104-108 re-enables the tap on `.tapDisabledByTimeout` / `.tapDisabledByUserInput`, but does NOT
  replay a lost release (fixed in open PR #156, below).
- BuddyDictationManager.swift:95 `currentShortcutOption = .controlOption`. Modifier-only shortcut
  detected from `flagsChanged` (163-177). Space variants use key code 49 (96).
- CompanionManager.swift:473-540 `handleShortcutTransition`: on press, cancel response task, stop TTS
  (494-497), start dictation; on release, cancel pending start task and stop (528-536).

### Microphone capture
- BuddyDictationManager.swift:266 one long-lived `AVAudioEngine()` for the app lifetime.
- :549-559 `inputNode.outputFormat(forBus: 0)`, `installTap(onBus: 0, bufferSize: 1024, format:
  inputFormat)`, `prepare()`, `start()`. Default input device, no device selection, no format guard,
  no `AVAudioEngineConfigurationChange` observer.
- Stopped on release: :494-495 `audioEngine.stop(); inputNode.removeTap(onBus: 0)`.
- Level meter: :687-721 RMS x 10.2, clamp 0..1, decay 0.72 per buffer, history 44 samples every 0.07 s
  (219-222). UI only; not used as a gate.
- Conversion: BuddyAudioConversionSupport.swift:11-69 `AVAudioConverter` to Int16 mono 16 kHz,
  recreated when the input format description changes (28-31). Same pattern as our `AudioFeed`.

### Permissions
- :763-788 one in-flight permission Task shared by rapid presses, plus a 1.0 s cooldown (773) because
  "macOS can briefly report .notDetermined even after the user tapped Allow". Issue #145: the cooldown
  ignores a Speech Recognition denial (open; fix PR #146).
- :360-367 `NSApplication.shared.activate(ignoringOtherApps: true)` and a 200 ms sleep before
  requesting, so the system sheet appears in front for an `LSUIElement` app.
- Deep links to Settings panes: :834-848
  (`x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone`).

### STT: three providers behind one protocol
- BuddyTranscriptionProvider.swift:11-30 protocol: `appendAudioBuffer`, `requestFinalTranscript`,
  `cancel`, `finalTranscriptFallbackDelaySeconds`. Factory default (Info.plist
  `VoiceTranscriptionProvider = assemblyai`).
- **AssemblyAI (cloud, default)**, AssemblyAIStreamingTranscriptionProvider.swift
  - Short-lived token from the author's Cloudflare Worker (22, 61-84; worker/src/index.ts:82-107,
    `expires_in_seconds=480`). Raw audio goes to AssemblyAI.
  - `wss://streaming.assemblyai.com/v3/ws` with `sample_rate=16000`, `encoding=pcm_s16le`,
    `format_turns=true`, `speech_model=u3-rt-pro`, `keyterms_prompt` JSON (111, 447-462).
  - Key release sends `{"type":"ForceEndpoint"}` (205), then waits up to 1.4 s
    (`explicitFinalTranscriptGracePeriodSeconds`, 113) for an `end_of_turn`/formatted turn; manager
    falls back at 2.8 s (115).
  - Turns kept by `turn_order`; a formatted turn is never overwritten by an unformatted one (319-323).
  - On socket error while finalising, delivers the partial instead of failing (397-402).
  - One shared `URLSession` for all sockets (30-34): "Creating and invalidating a URLSession per session
    corrupts the OS connection pool and causes 'Socket is not connected' errors".
- **OpenAI (cloud)**, OpenAIAudioTranscriptionProvider.swift: buffers PCM16 in memory (110-120),
  uploads one WAV to `/v1/audio/transcriptions` on release (122-131). Fallback 8.0 s (60).
- **Apple Speech (local fallback)**, AppleSpeechTranscriptionProvider.swift: `SFSpeechRecognizer`
  (locale current, then en-US, 44-57), `SFSpeechAudioBufferRecognitionRequest`,
  `shouldReportPartialResults`, `taskHint = .dictation`, `addsPunctuation`,
  `requiresOnDeviceRecognition = true` when supported (86-92). `endAudio()` on release (104-108).
  Fallback 1.8 s (61). Older API than our SpeechAnalyzer.
- Keyterms: BuddyDictationManager.swift:652-685, fixed list ("Claude", "Xcode", "localhost" ...) plus
  contextual terms, deduped case-insensitively. Equivalent to our
  `AnalysisContext.contextualStrings` (WakeWord.swift:222-224).
- Endpointing is the key release. The manager's own fallback is 2.4 s default (219), per-provider
  override (491-511).

### LLM
- ClaudeAPI.swift: SSE streaming via the Worker `/chat` (worker index.ts:51-80), default model
  `claude-sonnet-4-6` (CompanionManager.swift:111), `max_tokens 1024` (ClaudeAPI.swift:144), all
  screens as JPEG with every turn, last 10 exchanges (CompanionManager.swift:691-694).
- Latency trick: ClaudeAPI.swift:21-36, 64-75. `.default` (not `.ephemeral`) session so TLS session
  tickets are cached, and a HEAD request at init to pre-warm TLS before the first large request.
- Text is streamed but ignored until complete (618-620); TTS starts only after the full answer.

### TTS and playback
- ElevenLabsTTSClient.swift: POST to Worker `/tts` -> ElevenLabs `eleven_flash_v2_5`, stability 0.5,
  similarity 0.75 (39-46). The header comment says "streaming endpoint so playback begins before the
  full audio has been generated", but the code is `session.data(for:)` (50), which waits for the whole
  MP3, then `AVAudioPlayer(data:)` + `play()` (65-67). So no streaming at all: full LLM answer, then
  full audio download, then playback.
- Plain `AVAudioPlayer`, system default output, no engine, no player node.
- Fallback on any error: `NSSpeechSynthesizer` speaking a fixed "out of credits" line
  (CompanionManager.swift:761-766), not retained, so it cannot be stopped (PR #153 fixes that).

### Echo
- None. Echo cannot happen because the mic engine is stopped on key release
  (BuddyDictationManager.swift:494) and TTS starts later. If the user holds the key while the answer
  plays, the press already stopped the player (CompanionManager.swift:496), so there is still nothing
  to hear. This is the "mute while speaking" option, enforced by the input model.

### Interruption
- Only by pressing the hotkey again: CompanionManager.swift:494-497 cancels `currentResponseTask`,
  `stopPlayback()`, clears pointing. `sendTranscriptToClaudeWithScreenshot` also cancels on entry
  (587-588). `Task.checkCancellation()` before playback (ElevenLabsTTSClient.swift:63).
- Issue #36 (open): users did not know how to stop it; a press of both keys is awkward. PR #153
  (open) adds a standalone Control tap to stop speech, keeps `voiceState = .responding` while audio
  plays, and retains the fallback synthesizer.

### State machine
- CompanionManager.swift:17-22 `idle / listening / processing / responding`, derived from dictation
  flags (440-460). `.responding` is set right after `play()` (706) and then immediately reset to
  `.idle` when the task ends (721-724), so the state does not reflect real playback (PR #153).
- Transient overlay hide polls `isPlaying` every 200 ms (738-741).

## Privacy
- Default path sends raw microphone audio to AssemblyAI, screenshots of every screen plus transcript
  to Anthropic, and reply text to ElevenLabs, all through the author's Cloudflare Worker.
- ClickyAnalytics.swift:83-95 sends the full transcript and full AI response to PostHog
  (`user_message_sent`, `ai_response_received`). Issue #34 (open) and PR #81 (open) call this out;
  #34 also notes the Worker is an open public proxy for paid APIs.
- Only the Apple Speech fallback keeps audio on device.

## Issues and PRs (all states; 47 issues, 109 PRs)

Voice-relevant:
- #2 open: "Permission given but microphone is not turning on". No reply.
- #7 open: non-English answers wrong language; "audio was cut off or truncated" reported often. PR #28
  and #100 address language.
- #35 open: activation feels slow; the user blames mic start delay plus round-trip latency vs a
  browser tab.
- #36 open: no obvious way to stop it speaking. PR #153 open: single Control tap stops speech.
- #142 open: callbacks from a cancelled transcription session mutate the next one (closures capture
  only `self`). PR #143 open: per-session identifier. (Chirkut's `WakeListener.turn` already guards
  this: WakeWord.swift:174, 228, 242.)
- #145 open / PR #146 open: permission cooldown ignores Speech denial.
- #130 open / PR #131 open: stale `currentResponseTask` handle left the overlay stuck.
- PR #156 open: **mic-switch hang**. Root cause chain from the PR body: the long-lived engine stays bound
  to the old input, reports 0 Hz / 0 channels or delivers nothing; CoreAudio work blocks the main
  thread where the CGEvent tap runs; macOS disables the tap (`tapDisabledByTimeout`) and the key
  release is lost; with the release lost, `guard !isDictationInProgress` ignores every later press.
  Fixes: fresh `AVAudioEngine` per recording; refuse 0 Hz / 0 ch input with a friendly error;
  observe `AVAudioEngineConfigurationChange` and finish with what was heard; on tap re-enable, re-sync
  with physical key state; a 0.25 s watchdog while pressed that reads
  `CGEventSource.flagsState(.combinedSessionState)` / `keyState(...)`; a new press resets a stuck
  session. Also Kokoro-82M local TTS via mlx-audio on 127.0.0.1:8881, sentence-pipelined (next sentence
  synthesised while the current plays, about 0.3 s per sentence on M-series GPU, about 5x slower in
  Docker CPU), falling back to `AVSpeechSynthesizer`.
- PR #68 open: Supertonic on-device TTS (ONNX, "about 167x realtime") and Parakeet on-device STT via
  FluidAudio. PR #47 closed: local Parakeet over a WebSocket server. PR #52 closed: migrate STT to
  ElevenLabs Scribe v2 Realtime. PR #144 open: default to Apple Speech and the macOS voice.
- No issues about macOS version compatibility for audio, echo, or voice processing.

## Line by line against Chirkut

| Concern | Clicky | Chirkut | Note |
|---|---|---|---|
| Activation | Listen-only CGEvent tap, ctrl+option hold (GlobalPushToTalkShortcutMonitor.swift:57) | Carbon `RegisterEventHotKey` press/release (Sources/Chirkut/HotKeys.swift:31, 52-59), no Accessibility needed; plus hands-free "Hey Chirkut" (HeyChirkut.swift) | Ours is ahead. Clicky has no wake word. |
| Lost key release | Tap re-enable only (main); PR #156 adds physical-key watchdog | `VoiceInput.maxDuration` 60 s backstop (VoiceInput.swift:58) | Adoptable: poll physical key state while held. |
| Mic engine lifetime | One engine forever (BuddyDictationManager.swift:266); PR #156 moves to fresh engine per recording | Fresh engine per push-to-talk (VoiceInput.swift:135); wake mic is `AVCaptureSession` pinned to built-in mic (WakeWord.swift:321-343) | Ours already matches the PR #156 fix. |
| 0 Hz / 0 ch input | Crash risk on main; guard added in PR #156 | Guarded (VoiceInput.swift:138) | Same. |
| Device change | None on main; PR #156 observes `AVAudioEngineConfigurationChange` and finishes with partial text | Wake path: `runtimeErrorNotification`, `wasDisconnectedNotification`, wake, 2 s restart (WakeWord.swift:340, HeyChirkut.swift:137-179). Push-to-talk `VoiceInput`: no observer | Gap: VoiceInput could finish with what was heard on a configuration change. SpeechPlayer restarts the engine on next play only (VoicePack.swift:265-266). |
| VAD | None (key = endpoint) | `SpeechGate` RMS gate, ratio 1.6, floor 0.0035, 1.2 s pause, 20 s cap (WakeWord.swift:126-150); 1.8 s stillness (261-267) | Nothing to take. |
| STT | AssemblyAI cloud default; OpenAI cloud; SFSpeechRecognizer fallback | SpeechAnalyzer + SpeechTranscriber / DictationTranscriber, on device | Ours is local and newer API. |
| Final transcript wait | ForceEndpoint + 1.4 s grace, 2.4-8.0 s fallbacks; partial delivered on error | `finalizeAndFinishThroughEndOfInput` with a 4 s guard (VoiceInput.swift:183-189) | Same idea. Clicky's "deliver partial on error" (AssemblyAI...:397-402) is worth checking we do: our `resultsTask` returns what it has. |
| Vocabulary hints | `keyterms_prompt` list (652-685) | `contextualStrings` ["Hey Chirkut", "Chirkut"] (WakeWord.swift:223) | Possible: feed app/site names on screen as contextual strings, as Clicky feeds `contextualKeyterms`. |
| LLM to voice | Waits for full answer, then full MP3 | Sentence-by-sentence from the streaming answer (SpokenReply.swift:40-50, 62-83) | Ours is ahead. |
| TTS | ElevenLabs cloud via `AVAudioPlayer`; fallback NSSpeechSynthesizer | AVSpeechSynthesizer or local pack (Supertonic/Mithi) through `AVAudioEngine` + `AVAudioPlayerNode` + `AVAudioUnitTimePitch` (VoicePack.swift:248-271) | Ours is local; the player node is already the shape the single-engine echo experiment needs. |
| Echo | Impossible by design (mic off while speaking) | No AEC; `isEchoFree` = Bluetooth output (WakeWord.swift:168, 369-381), text echo match, 0.3 s forget after answer (HeyChirkut.swift:338-348) | Nothing new. |
| Interruption | Hotkey press cancels task + stops player (CompanionManager.swift:494-497) | Name or stop word or 3+ words when echo-free (HeyChirkut.swift:230-236, 265-268) | PR #153's single-key stop is the only idea. |
| Stale callbacks | Bug #142 | `turn` counter guards (WakeWord.swift:174, 203, 228, 242) | Ours already safe. |
| Privacy | Audio to AssemblyAI; transcript and answer to PostHog | Audio never leaves the Mac | Ours is ahead. |

## Adoptable ideas, ranked

1. Lost-release watchdog for the voice key (PR #156 diff, `isShortcutPhysicallyHeldRightNow`): while
   recording, every 0.25 s read `CGEventSource.flagsState(.combinedSessionState)` and
   `CGEventSource.keyState(.combinedSessionState, key:)`; if the key is up, treat it as released. Our
   backstop is 60 s. Unverified for Carbon hotkeys: check whether `keyState` needs Input Monitoring on
   macOS 27 before relying on it.
2. Finish push-to-talk on device change (PR #156): observe `AVAudioEngineConfigurationChange` on the
   `VoiceInput` engine and call `stop()` to return the partial transcript instead of hanging or losing
   it. Our wake path already handles device loss; `VoiceInput` does not.
3. A single-key "stop talking" (PR #153, issue #36): a bare Control tap (press and release with no
   other key) stops speech without starting a recording. For us this would be a tap of the voice key,
   or a stop that does not require "Hey Chirkut, stop" on speakers where interruption is disabled.
4. TLS pre-warm and `.default` session for the first cloud call (ClaudeAPI.swift:21-36, 64-75). Only
   relevant to Chirkut's cloud providers.
5. Contextual vocabulary from the screen (BuddyDictationManager.swift:290-292, 652-685): add the
   frontmost app name and visible window titles to `AnalysisContext.contextualStrings` for the
   push-to-talk transcriber.
6. Permission request hygiene (BuddyDictationManager.swift:360-367, 763-788): activate the app and wait
   200 ms before the system sheet; share one in-flight request across rapid presses.

## Not adoptable / nothing to learn

- Echo cancellation, voice processing, VAD, barge-in by voice, wake word: absent.
- Kokoro via mlx-audio (PR #156) needs a Python venv and a localhost server; we already run local
  packs. Its sentence pipelining matches what SpokenReply already does.
