# Speech recognisers for Hindi, Hinglish and English (2026-12-14)

Local recognisers measured against Apple Speech on an Apple M5 running macOS 27.3, to choose the second ear's
recogniser. Each engine ran on its own, after a warm-up call. Lower is better.

The sets: 25 FLEURS Hindi clips, 20 FLEURS English clips, and 25 clean MUCS 2021 Hinglish clips. rWER is
word error after romanizing both sides, so writing "save" for "सेव" is not counted as an error. RTF is
processing time divided by speech length.

| Recogniser | Runs on | Hindi WER | Hinglish rWER (20 sound clips) | English WER | RTF |
|---|---|---|---|---|---|
| SraVaani-1.0 (ARTPARK-IISc, MIT, gated) | CPU, TorchScript | 8.8 | 32.8 | 24.3 | 0.032 |
| IndicConformer 600M, RNNT (AI4Bharat, MIT, gated) | CPU, ONNX | 9.7 | 32.8 | no English | 0.025 |
| Maya Transcribe (Qwen3-ASR fine-tune, Apache-2.0) | GPU, MLX | 9.2 | 35.0 | 102 (Hindi letters) | 0.132 |
| **IndicConformer 600M, CTC, through sherpa-onnx (this app)** | CPU, INT8 | **10.7** | **32.1** | no English | **0.014** |
| IndicConformer 600M, CTC, upstream pipeline | CPU, ONNX | 10.8 | 32.5 | no English | 0.017 |
| Qwen3-ASR 0.6B, full precision | GPU, MLX | 18.2 | 37.6 | 3.4 | 0.129 |
| Apple Speech | on-device | 25.3 | 37.6 | 12.3 | 0.028 |
| Whisper large-v3-turbo | GPU, MLX | 31.4 | 42.3 | 5.2 | 0.110 |

## What it means for the second ear

- **IndicConformer through sherpa-onnx loses nothing to the conversion.** `scripts/make-indic-ear.py` turns the
  upstream release into one INT8 file that the bundled sherpa-onnx 2.0.3 runs. Its Hindi WER is 10.7%, against
  10.8% for AI4Bharat's own pipeline, at RTF 0.014.
- **It has no English and no name hint.** It writes every sentence in Hindi letters. The existing guard
  (`SecondEar.prefersDictation`) keeps dictation's words for English sentences. CTC decoding cannot be biased
  toward "Chirkut" the way transcribe.cpp's vocabulary hint biases Qwen3-ASR.
- **It struggles with the test computer voice.** On Supertonic reading "Hey Chirkoot, aaj Mumbai mein weather
  kaisa hai?", Qwen3-ASR wrote "चिरकुट आज मुंबई मेन वेदर कैसा है?". IndicConformer wrote "है छ कू रइज मुंबई ..."
  and missed the name. The input was an English-accented synthetic voice, so a real Indian voice needs its own
  check. Until then Qwen3-ASR stays the default, and IndicConformer is a choice in Settings.
- **Apple's Hindi model is on-device only after a silent download.** On the first request, macOS reported no
  on-device Hindi and sent the audio to Apple. Minutes later the model had installed, and every clip ran
  on-device. Anything using Apple Speech for Hindi should check `supportsOnDeviceRecognition`.

## Caveats

- **Small sets.** Gaps under about 5 points are noise.
- **Possible overlap with training data.** SraVaani reports its own results on FLEURS and MUCS, and Maya chose its
  checkpoint on half of those test sets, so either may have seen these clips. IndicConformer and Qwen do not fully
  disclose their training data.
- **Five of the 25 MUCS clips have broken references.** The audio contains speech the reference leaves out, or
  differs from the reference entirely. The Hinglish column uses the other 20.
- **Read speech and tutorials, not chat.** Clips recorded in real use would settle the Hindi and Hinglish ties.
