# Strata as an optional big brain, 2026-12-15

[Strata](https://github.com/Niko1221/Strata) (MIT) runs large mixture-of-experts models on ordinary machines: it keeps the
experts in use on the GPU and reads the rest from RAM or the drive. The `strata-engine` account on Hugging Face publishes
the packs. Read from the model cards and the Strata README on 2026-12-15; nothing here was run on this Mac.

## The packs

| Model | Size | Licence | Smallest download | Same next word as the original | Mac speed on the card |
|---|---|---|---|---|---|
| Qwen4-35B-A3B | 35B, about 3B per token | Apache-2.0 | 11.49 GB Compact pack + 11.52 GB lookup file (PLE) | Compact 89.3%, Balanced 96.8%, Ultra 97.6% | M5 Max: 79 to 80 tokens/s with Compact. "Starts" on a 16 GB Mac, no speed given |
| Inkling 2 Mini | 26.4B, 3.4B per token, reads images | Apache-2.0 | 10.47 GB (SQ-10) | SQ-10 92.35%, SQ-15 96.68%, SQ-20 100% | M4 Mac mini 32 GB: 27.6 tokens/s (SQ-10). M5 Max: 100 to 115 |
| Inkling 2 Mini DFlash2 | a 552 MB draft add-on for Inkling | Apache-2.0 | 552 MB | not a model | not given |
| Ling-3.2-Air | 124B, 5.5B per token | MIT | 86.85 GB | not checked | M5 Max: up to 94.8 tokens/s |
| Hy4 Flash | 220B, 12B per token | Tencent Hy licence (not open source) | 129.61 GB | not checked | not checked |

The packs are Strata's own `.strata` format (quantization-aware trained), so llama-server cannot load them and
`training/` cannot fine-tune them.

## Fit for Chirkut

- **Not the default brain.** Chirkut runs next to the user's apps. Gemma 4 E4B takes about 4 GB
  (`docs/research/task-suite-2026-12-15.md`); the smallest Strata setup takes 10 to 23 GB, so on 16 GB most of it would be
  read from the drive while answering.
- **An optional big brain on 32 GB and more.** Strata serves OpenAI- and Anthropic-compatible APIs (its README), the way
  Chirkut already talks to llama-server, so a backend would be small. Qwen4-35B-A3B is the text candidate, Inkling 2 Mini the
  one that also reads images (Phase 6, the vision tier).
- **Not checked yet:** how well either calls tools, which matters more than the next-word figures on the cards; whether
  Strata's API passes tool calls through; memory and speed on a 16 GB or 32 GB Mac; Hy4 Flash's licence terms.

## Before adding it

Run the task suite (`CHIRKUT_TASK_SUITE`) and `scripts/brain-test.py` against Strata's API on a 32 GB Mac, next to Gemma 4
E4B. Add it to Settings only if it passes more tasks, and show its memory cost there like the other local models.
