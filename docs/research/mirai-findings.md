# Mirai (trymirai.com): what to follow (read 2026-12-02)

Sources: trymirai.com, /overview, /inference-runtime, /blog/towards-ambient-ai,
/blog/the-computer-should-know-the-way, /blog/speculative-decoding-in-uzu, cellcog.ai's write-up,
github.com/trymirai/uzu. Marked "unverified" where Mirai publishes nothing.

## What it is

- A Mac agent in closed beta since 2026-12-01: type (voice planned) a task, "your Mac does it"
  (find a photo and send it, gather receipts into a zip, draft an email reply). Fully on device,
  no cloud fallback. **Requires macOS 27**; Chirkut targets 26.
- Model: Qwen3.5 9B post-trained (SFT on traces from larger models, RL rewarding speed),
  quantized. Their own eval: 77% of tasks under a minute vs 95% for a frontier cloud model.
  No published weights for the agent model.
- Engine: **uzu**, their own Rust + Metal inference engine, **MIT**, Swift Package
  (`github.com/trymirai/uzu`, 0.7.7), with chat streaming, structured output, tool calls,
  vision, model download, cloud chat, and an OpenAI-compatible CLI server. Own model format
  (models on huggingface.co/trymirai, e.g. Qwen3.5-0.8B-M, Apache-2.0); GGUF does not load.
  Their benchmark (M5 Max, Qwen3.6 27B): 132 tok/s vs llama.cpp 46 vs MLX 33; speculative
  decoding on by default.

## Design rules worth adopting (from their essay)

1. **Operations before pixels.** "If there's an API for it, it calls the API": Spotlight,
   recent files, open files and URLs, clipboard, web fetch, notifications, Shortcuts, App
   Intents, system settings, Notes, Reminders. Screen vision only as a fallback, inside re-read,
   retry, clarify.
2. **Reversible actions.** Snapshot before overwriting, keep previous setting values, an undo
   log; then act on high confidence and ask only when context is missing or the change matters.
3. **Latency budget at p95 from end of speech:** about 100 ms "heard you", 0.3 to 0.5 s median,
   under 1 s for 95%. Start preparing while the user still speaks.
4. **Results that never block:** a short line and the time taken; redirect by speaking.
5. **Preference ledger:** "from now on, always..." becomes a stored, reviewable default.
6. **Say when anything leaves the device.**

## For Chirkut

Chirkut already has on-device inference (llama-server, Apple Foundation Models), the Qwen3.5
family, and approval cards before acting (Mirai has not shipped confirmations yet). Next: try
uzu behind the same OpenAI-compatible interface and benchmark against llama-server's 148 tok/s
for Qwen3.5 0.8B on this M5, then build the tool layer operations-first.
