# Listening and interruption: where Chirkut stands and what to build next (2026-12-09)

Detailed sources: [listening-openjarvis.md](listening-openjarvis.md) (OpenJarvis read line by line against our code),
[listening-barge-in-sources.md](listening-barge-in-sources.md) (other agents, Apple audio, papers; every claim tagged
verified, secondary or unverified), [uzu-engine-fit.md](uzu-engine-fit.md) (the uzu inference engine),
[listening-clicky.md](listening-clicky.md) (Clicky, MIT: push-to-talk only, no echo cancellation, cloud speech),
[listening-openwhispr.md](listening-openwhispr.md) (OpenWhispr, MIT), [listening-handy.md](listening-handy.md) (Handy, MIT).

## What we measured today

- In the user's room, a steady hum near 0.015 RMS raised the speech gate's bar (2.5 times the noise) above a voice
  across the table. Speech never reached the recogniser, conversations timed out after 2 or 3 turns, and the user
  had to lean in. Fixed on `fix/hands-free-listening` (ratio 1.6, every sound goes to the recogniser while a
  conversation is open). The next real conversation ran 15 turns.
- Chirkut answered sentences the user dictated into another app. Fixed: while another process records from a
  microphone (CoreAudio `kAudioProcessPropertyIsRunningInput`), the conversation ends and Chirkut stays deaf.
- With people talking in the room, Apple's dictation sometimes loses or rewrites the name ("Sudarshan", "Chiku",
  "Shri kuthe"). No gate setting fixes that.
- The user's Mac had microphone input at 44 of 100.

## What the field does

Nobody in the open-source agent frameworks cancels echo themselves. They rely on the browser's WebRTC, the phone,
Apple's voice processing or a hardware DSP. Without one of those, every project does what Chirkut does today: mute
or ignore the microphone while speaking, require a keyword, or require several words. Pipecat closed its
"bot interrupts itself on speakers" issues as out of scope. LiveKit's issue #315 on the same problem has been open
since May 2024. Gemini Live's quickstart says to use headphones.

OpenJarvis has no hands-free mode on its main branch. Its best unmerged work (PR #1352) arrived at nearly our design,
which confirms the approach and gives a few refinements listed below.

Chirkut has one advantage most of them lack: it makes its own speech, so it holds the exact signal an echo canceller
needs as a reference.

## The plan, by impact against effort

1. **Make Apple's echo cancellation work (one experiment first).** Our earlier failure ("failed to run downlink DSP")
   matches the three public reports of that error: an engine with voice processing on input only, playback in a
   separate engine, or a second capture of the same microphone. The setup to try is one `AVAudioEngine` that both
   captures and plays the reply through a player node, voice processing turned on while stopped, built-in
   microphone with built-in speakers, the player rendering silence when idle, and a rebuild on configuration
   changes. Measure how much of the reply still reaches the recogniser. If it works, the user can interrupt with
   plain words on speakers. Unverified until tried on this Mac.
2. **If it fails, a permissive software echo canceller** with our reply as reference: FluidAudio LocalVQE
   (Apache-2.0, Swift and CoreML, beta) or WebRTC AEC3 (BSD-3). Align the playback delay first.
3. **Cheap guards that help in any case** (from OpenJarvis #1352 and Pipecat):
   - mute the microphone for about 350 ms after every sound Chirkut makes, including the pop and tink sounds;
   - freeze the gate's noise estimate while Chirkut speaks, so its own voice does not raise the bar;
   - judge a sentence by the state it started in, so speech begun during an answer still needs the name;
   - drop recognised words that match what Chirkut said in the last few seconds plus an 800 ms tail, comparing
     Devanagari and Latin spellings (Pipecat PR #6572, merged 2026-11-06);
   - say "I can barely hear you" when a phrase ends with almost no sound (OpenJarvis #519: a closed lid muffles the
     built-in microphone by about 14 dB).
4. **Interruption rule once echo is handled:** at least 0.5 s of speech and 2 or 3 words that are not echo, or its
   name or a stop word at any length. Pause the reply rather than cancel it; resume if no real words follow within
   1 to 2 s (LiveKit `false_interruption_timeout`). Ignore short backchannels: "haan", "achha", "theek hai", "hmm".
5. **End of turn:** Silero VAD (MIT) and Smart Turn v3 (BSD-2, 8 MB, supports Hindi) instead of a fixed silence.
6. **Distance:** macOS gives apps one microphone channel, so no beamforming of our own. Apple suggests
   `AUSoundIsolation` for in-app voice isolation; RNNoise (BSD-3) and DeepFilterNet (MIT/Apache) are alternatives.
   Apply them to the gate first and test the recogniser path on Hinglish clips, since enhancement can hurt
   recognition.
7. **Later:** accept only the enrolled user's voice (a speaker embedding), which also rejects a television or other
   people in the room.

## From Clicky

Clicky never attempts echo cancellation; it avoids the problem by being push-to-talk only, and a second press
stops the reply. Worth taking: a watchdog for a lost key release (its PR #156), ending push-to-talk cleanly when
the microphone changes, a single-key way to stop speech on speakers (issue #36), and the front app and window names
as recognition hints. Its audio goes to a cloud recogniser and its transcripts and answers to an analytics service,
which Chirkut must never do.

## Built since (2026-12-09)

Plan item 1 works. One `AVAudioEngine` with voice processing listens and plays Chirkut's voice for the length of
a conversation (`DuplexAudio`). A reply played through it left the recogniser nothing; the user's voice came
through, alone better than without it. Talking over an answer holds it; a sentence goes to the judge; its name,
a stop word or a goodbye cut in at once. The user's trial passed. The switch to the engine loses nothing: the
capture session keeps feeding the recogniser until the engine delivers.

## From OpenWhispr and Handy

Both are MIT, push-to-talk dictation apps without hands-free modes. What is worth taking:

- **Recognise the user's voice** to ignore other people in the room: OpenWhispr matches a CAM++ voice
  fingerprint (28 MB, 192 dimensions) at cosine 0.60, about 99% right and 2% wrong. Model licence unchecked.
- **Learn the name's mishearings exactly**, never by fuzzy matching at run time: OpenWhispr removed its fuzzy name
  detector after false triggers (#2182, #3615); Handy's fuzzy rule would turn "circuit" into the name.
- **A second recogniser for the name and for Hinglish:** transcribe.cpp (MIT) runs Qwen3-ASR (Apache-2.0) with
  real decoder biasing. Handy's FLEURS Hindi error rates: Qwen3-ASR-1.7B 7.8%, nemotron-3.5 streaming 0.6B 8.6%
  (lists hi-IN), Qwen3-ASR-0.6B 12.7%, whisper-large-v3 17.1%. Read Devanagari speech, so Hinglish in Latin
  letters is unmeasured. Qwen3-ASR recites its word list on silence, so only behind the speech gate.
- **Gain for quiet audio** outside conversations (OpenWhispr #1974: under 0.02 RMS raised to 0.08), after a test
  on Hinglish clips.
- **Turn-taking numbers** from OpenWhispr #3154: Smart Turn at 0.8, 1.2 s maximum silence, 0.15 s minimum speech,
  30 s turn cap.
- **Bluetooth:** all-zero input means a silent microphone, not silence (AirPods while an iPhone plays).
- **Cautions:** vocabulary hints flipped English into another language (OpenWhispr #2628); trimming audio before
  recognition doubled errors (#2998).

## Bugs found in our code

- `SoundOutput.isHeadphones` treats any Bluetooth output as headphones. On a Bluetooth speaker, Chirkut would trust
  that it cannot hear itself and could interrupt its own answers.
- The pop and tink sounds play while the microphone is fully open, with no mute after them.

## Licences to avoid

openWakeWord's bundled models (CC BY-NC-SA), the LiveKit turn-detector model (LiveKit Agents only), TEN VAD
(clause against competing use), Picovoice Cobra (access key), EitanWong/AEC3 (no licence).

## uzu

Do not switch now. No small Gemma 4 E4B checkpoint exists for it, it has no logprobs and no GBNF (the judge needs
both), it requires macOS 27, its Swift package downloads a vendor-built binary, and it calls private Apple
functions. One independent test found faster decoding but a slower first token on a cold start, which is what a
voice reply feels. Worth a separate timed proof later, outside the app.
