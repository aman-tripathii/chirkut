# How to make Chirkut feel alive (2026-12-07)

Three attempts were rejected by the owner: still pictures in the notch, a small character drawn in
code, and the owner's drawings hopping between frozen poses. All lacked the same thing: the drawing
itself never moved.

## What living characters have

- Every action is a clip with an enter, a loop and an exit (OpenPets: `running-left-enter`,
  `running-left`, `running-left-exit`; 60 clips for one pet).
- Every clip starts and ends on one shared neutral pose, so any action can follow any other.
- Small random fidgets between actions, never the same one twice (blink, look, scratch, stretch).
- Eyes that follow the pointer and look before the body moves.
- Weight: feet that do not slide, a crouch before a jump, hair that settles last.

## Ways to get there

| Way | Looks like the art | Alive | Cost | Verdict |
|---|---|---|---|---|
| AI video clips from the art, background keyed out | Yes, fur included | Highest: full motion | About $0.07 a second of video (unverified); clip quality needs selecting | First choice |
| Rive rig (bones and meshes on the art) | Close; fur moves as a flat sheet | High, and reacts to anything live | $9 a month to export; MIT runtime for macOS; a skilled rigger | Second: for talking, if clips are not live enough |
| Spine | As Rive | High | $379 Professional for meshes; macOS runtime | Rive is cheaper |
| Live2D | Very good faces | High for a talking bust, weak for walking | Small makers exempt, except expandable apps; C++ SDK, OpenGL on macOS | Not for a walker |
| 3D model with fur | Needs remaking | High | A modeller; fur is heavy | Not now |
| Frame by frame by an animator | Perfect | Highest | Expensive | If Chirkut earns money |

## Pipeline

1. One neutral drawing on flat green, standing, arms relaxed, no ground shadow.
2. Gemini Omni 1.2 Flash (replaced Veo in the Gemini API, shut down 2026-10-22) takes a first and a
   last frame, 3 to 10 s. Use the neutral drawing as both: the clip returns to where it began.
   Walk: a side view as both, so it loops.
3. Key out the green, add the paper rim, trim, encode as HEVC with alpha (AVPlayerLayer draws it
   transparent since macOS 10.15).
4. In the app: the existing brain picks clips; the window moves at the walk's own stride, so feet
   do not slide; short crossfade as a safety net.
5. Live eyes: in the resting clip the pupils are removed and drawn live, so it looks at the pointer.
6. Voice later: listening, thinking and talking loops, the mouth driven by the voice's loudness.

Invisible SynthID stays in the clips. Commercial terms: check before launch.

## Gate

Three clips first: resting, walk, "needs you". The owner judges a recording before any more is made.

## Built (2026-12-07)

The owner approved the three-clip test. 35 clips (29 generated, some also reversed) are in
design/character/clips, made with design/character/tools, for about $9.50. Measured: 6% CPU for the
whole app with the character out, 61 MB of memory. Not yet: live pupils, and the voice agent
(listen, think and talk clips are ready for it).

## Blender test (2026-12-07)

design/character/blender/chirkut3d.py builds the character in 3D in code (Blender 5.3, EEVEE, about
14,000 fur strands, half a second a frame) and poses it: eyes that follow a point, head lag, a walk
with planted feet. Run headless with `blender -b -P`; MCP for Blender was not needed. Compared beside
the clips for the owner to judge: gains live gaze and full control, loses the pencil look and the
acting.

## The live puppet (2026-12-08, replaces the clips)

The owner liked the clips but not that they repeat and cannot obey ("no liberty"). A 3D version with
flat ink strands came close, but still looked like an imitation. So the character is now his own
artwork, cut into parts by design/character/puppet/parts.py (from the drawings and a few clip
frames) and moved live: CreatureBody (springs), CreatureActs (activities as lists of poses, rolled
anew each time), CreatureBrain (what to do), CreaturePuppet (SpriteKit, warped sprites).

- Any pose can follow any other, so a session that needs you interrupts at once.
- Measured with it out: 6.5% of one core and 103 MB for the whole app; 0.3% and 37 MB with it off.
- The clip player froze the app once: AVAssetReader's copyNextSampleBuffer never returned on the
  main thread. The clips are gone from the app (they remain in git history and with the owner).
- Look at every activity: `CHIRKUT_SHEET=/tmp/acts.png scripts/test.sh --filter CreatureBrainTests`.
- Not yet: lips that match words, a back view.

## Talking with it (2026-12-08)

With it out, holding ⌃⌥V talks with the character and not the Chat tab. SpokenCommand (English and
Hindi) runs whole-sentence orders at once, without a model: go, sit, sleep, dance, come here, go
home; scroll; the weather; find a file. Everything else goes to the assistant, and the answer shows
in a paper bubble beside it. The assistant has the same abilities as tools (weather, scroll,
move_character). Try it without a microphone: CHIRKUT_SAY="go sit on the left|come here".

## Hey Chirkut, clicks and mail (2026-12-08)

- No Apple speech engine knows "Chirkut". SpeechTranscriber hears "chocolate" and ignores hints;
  DictationTranscriber with hints hears "Chirkut", "Chiraku", "Chiku" or "Chaka". So WakeMatcher has
  that family built in, and the user can teach it by saying it four times. Custom pronunciations
  (SFCustomLanguageModelData) failed to build from a command line tool; not tried inside the app.
- Dictation never ends a phrase by itself: WakeListener finalizes at each pause.
- Cost of the recogniser: about 6% of a core while someone speaks. SpeechGate keeps it idle in quiet.
- It always uses the Mac's own microphone, so Bluetooth headphones keep their music quality.
- A spoken click presses only plain links and tabs at once; buttons, and labels that sound like
  sending, paying, deleting or agreeing, are asked about in the bubble (SpokenClick.needsAsking).
- "Check my email": Apple Mail when it is open, else Gmail through the extension (chirkut-chrome 0.2.0).
- Try recorded speech: `CHIRKUT_WAKE=<file> scripts/test.sh --filter WakeWordTests`.
