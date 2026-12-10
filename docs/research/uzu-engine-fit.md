# uzu (Mirai) evaluation for a closed-source macOS voice companion

Researched 2026-12-09. Repo cloned read-only at
/private/tmp/claude-501/s/413728079124/scratchpad/refs/uzu (HEAD 45f443f, 2026-12-09 02:42 UTC, tag 0.7.12)
and /private/tmp/claude-501/s/413728079124/scratchpad/refs/lalamo (HEAD 2026-12-08). Nothing was built or run.
Public model catalog response saved at /private/tmp/claude-501/s/413728079124/scratchpad/research/registry.json
(fetched with generic device data: "macOS / Apple silicon / 16 GB").

Context: today the app runs Gemma 4 E4B Q4 GGUF via llama-server, Apple SpeechAnalyzer (STT), Supertonic (TTS),
GBNF grammars plus top logprobs for a classifier, Hindi/Hinglish + English, M5 16 GB, macOS 26/27.

## 1. What it is, licence, maturity

- Rust inference engine for Apple Silicon (Metal), plus experimental Vulkan and CPU. README: "A high-performance
  inference engine for AI models." Bindings: Swift and Kotlin (uniffi), Python (pyo3), TypeScript (napi).
  Ships an OpenAI-compatible server (`mirai server`) and a CLI/Mac app via `brew install --cask mirai`.
- Licence: LICENSE file is MIT, "Copyright (c) 2025 Mirai Tech Inc." GitHub API reports MIT. lalamo (converter)
  is also MIT, same copyright.
- Maturity (GitHub API, 2026-12-09): 3,589 stars, 260 forks, created 2025-06-23, 1,213 commits, 239 commits in the
  last 30 days, top authors eugene 69, uuuvn 56, CCYeh 51. Releases: 0.7.8 to 0.7.12 all between 2026-12-05 and
  2026-12-09 (five releases in five days, two commits literally named "hotfix", #1327 and #1350). API is pre-1.0.
  Open: 9 issues, 12 PRs. Notable open issues: #1363 Qwen4-35B-A3B-S killed on load on a 16 GB M4; #1369 replies
  ending mid thinking; #792 persist prefilled prompt state across sessions; #824 per-request reasoning budget.
- macOS floor: commit 79ba7ad "Require macos 27 (#1322)", 2026-12-04, sets MACOSX_DEPLOYMENT_TARGET=27.0 and drops
  x86_64. Package.swift declares `.macOS("27.0")`, `.iOS("27.0")`. A macOS 26 user cannot run current releases.
- "legacy" path: commit #748 (2026-08-20) "Prepare for the big high level crate rewrite" and #759 (2026-08-24)
  "Big rename" moved backend-uzu to `crates/uzu-engine` and moved the high-level crate, bridge and all bindings into
  `crates/legacy/`. Nothing has replaced the Swift bindings yet. Package.swift at the repo root still builds the
  `Uzu` product from `crates/legacy/uzu/bindings/swift/Sources/Uzu`, and that directory was touched by every
  release through 0.7.12 (2026-12-09). So: maintained and shipping, but explicitly marked for a rewrite of the
  high-level API. Expect breaking changes.
- Swift package links a prebuilt binary: `.binaryTarget(url: "https://artifacts.trymirai.com/uzu-swift/releases/0.7.12.zip")`
  with checksum. You get a vendor-built xcframework; building from source needs their Rust toolchain
  (`cargo tools build ...`).

## 2. Models and format

- Own format. Checkpoints are config.json + model.safetensors + tokenizer.json exported by lalamo. No GGUF loading.
- Architectures in the engine: attention, sparse attention, short_conv (LFM2), delta_net (Qwen3.5/3.6 GDN), MoE,
  per-layer embeddings (`crates/uzu-engine/src/config/per_layer_embedding.rs`, needed by Gemma 3n/4 E-models),
  vision, classifier, decision models.
- Chat templates (`crates/legacy/hanashi/src/chat/hanashi/config/mod.rs`): functiongemma, gemma-3, gemma-4, lfm2,
  lfm2.5-instruct/thinking, llama-3.2, qwen3/3.5/3.6/3.8/4. Gemma 4 E4B-it tool-call stream parsing has a test
  (`crates/legacy/token-stream-parser/tests/test_token_stream_parser_gemma_4.rs`).
- lalamo specs (`lalamo/model_import/model_specs/gemma.py`) include google/gemma-4-E2B(-it) and gemma-4-E4B(-it).
  BUT the public `lalamo convert` (`lalamo/commands.py:149`) only writes a dtype (default BF16). Mirai-M/S/L
  quantized checkpoints come out of their own QAD pipeline. Self-converting Gemma 4 E4B gives roughly a BF16 size
  (about 15 GB class), unusable on a 16 GB machine shared with other apps.
- No Gemma 4 checkpoint on huggingface.co/trymirai (43 repos listed 2026-12-09) and none in the Mirai registry
  catalog (89 entries; Gemma 3 1B/4B/27B and FunctionGemma 270M only).
- trymirai HF repos: Qwen3.5 0.8B/2B/4B/9B (M/L/S), Qwen3.5-9B Dash/Ambient, Qwen3.6/3.8 27B, Qwen4-35B-A3B,
  LFM2.5 230M/350M/1.2B/2.6B (M/L), Muse-Glimmer-30B, Inkling-2-Mini, Flint-S, d3-flash (decision model), weaver.
- Checkpoint licences follow upstream: Qwen ones apache-2.0; LFM2.5 ones "other / lfm-open-license" (read the LFM
  terms before commercial use); d3-flash, Flint, Inkling, weaver apache-2.0. Gemma 4 upstream is apache-2.0
  (HF card for google/gemma-4-E4B-it).
- Sizes (safetensors): Qwen3.5-4B-M 2.84 GB, Qwen3.5-4B-S 1.31 GB, Qwen3.5-9B-S 3.68 GB, Qwen3.5-9B-M 6.11 GB,
  LFM2.5-2.6B-M 1.46 GB, LFM2.5-1.2B-Instruct-M 0.63 GB, Qwen3.5-2B-S 0.59 GB.
- Speech: no STT model support anywhere. TTS: Fish Audio S1-mini was added in #266 (2026-03-24); examples and README
  mentions removed in #653 (2026-07-28). The local backend today exposes chat, classification and decision only
  (`crates/legacy/uzu/src/engine/bridge/backend.rs`, no `as_text_to_speech_capable`). The TTS session API still
  exists in nagare/shoji, and the registry still lists `fishaudio:fishaudio-s1:0.8b`, but the engine bridge does not
  serve it. Treat TTS as dead.

## 3. Performance

Vendor numbers (trymirai.com/metrics and per-model pages, M5 Max 128 GB, macOS 27.0, benchmarked 2026-12-01, uzu
0.7.6, fixed ~1,355-token prompt, mean of 3 runs). Vendor-published, vendor harness
(`scripts/benchmarks/`), different memory metrics per engine (uzu session peak, MLX native peak, llama.cpp RSS),
llama.cpp run through llama-cpp-python 1.1.0 with unsloth Q4_K_S GGUFs:

| Model | Engine | Decode tok/s | Prefill tok/s | Memory |
|---|---|---|---|---|
| Qwen3.5-4B | uzu (Mirai-M) | 450 | 7,469 | 3.14 GB |
| Qwen3.5-4B | MLX 0.32.4 (4-bit) | 158 | 6,041 | 3.68 GB |
| Qwen3.5-4B | llama.cpp (Q4_K_S) | 138 | 3,982 | 2.55 GB |
| LFM2.5-1.2B-Instruct | uzu (Mirai-M) | 549 | 27,485 | 0.73 GB |
| LFM2.5-1.2B-Instruct | MLX (4-bit) | 516 | 22,817 | 1.45 GB |
| LFM2.5-1.2B-Instruct | llama.cpp (Q4_K_S) | 479 | 14,432 | 0.67 GB |

No TTFT column on their site. The 4B decode gap (450 vs 138) almost certainly includes their speculative decoding;
the LFM gap without big speculators is about 7% over MLX and 15% over llama.cpp.
Speculative-decoding blog (2026-09-03): 27B class, uzu 105 vs llama.cpp 30 vs MLX 26 tok/s (vendor).

Independent: lilting.ch, 2026-10-28, M1 Max 64 GB, macOS 27, Qwen3.5-9B 4-bit, uzu 0.6.13 vs llama.cpp, speculation
off (DFlash gated to M5): uzu decode 55 vs 37 tok/s (about 1.5x), but uzu prefill slower (225 vs 349 tok/s) and
single-shot TTFT worse (0.70 s vs 0.45 s on short Q&A, 22.7 s vs 18.9 s at 8K). Multi-turn TTFT better for uzu
(0.228 s vs 0.565 s median). Code task output broken in 5/5 runs (reasoning text leaking into code) on the Mirai
checkpoint. Concurrency: uzu flat at about 55 tok/s aggregate, llama.cpp scaled to 122 at 8 streams.
https://lilting.ch/en/articles/m1-max-llm-engine-benchmark
Issue #792 measures warm uzu prefill of 2,048 tokens on Qwen3.5-0.8B at about 900 ms (device not stated).
HN Show HN (2025, 186 points, item 44570048): skeptical comments, API key required at the time (no longer).
No Reddit threads found. No independent Gemma numbers anywhere.

## 4. Features we depend on

- Grammar: xgrammar-rs 0.2.8 underneath (`crates/uzu-engine/src/engine/language_model/grammar/`). Public API
  (`crates/legacy/shoji/src/types/basic/grammar.rs`) exposes only JsonAny, JsonSchema, Regex. No GBNF/EBNF input.
  xgrammar itself takes EBNF, so this is a small patch, but it is not in the API. GBNF grammars must be rewritten
  as JSON Schema or regex. Grammar can engage after a trigger (e.g. after `</think>`).
- Logprobs: none on chat replies. ChatReplyConfig has token_limit, sampling_policy, grammar, tool_turn_limit,
  sampling_seed only. Probabilities exist only for classifier models (logits + per-label probabilities) and for
  "decision models" (`DecisionModelConfig` with fixed `codes`, e.g. trymirai/d3-flash-M), which need a
  checkpoint exported as a decision model. A regular Gemma/Qwen chat checkpoint cannot be asked for top-k logprobs.
- Tool calling: yes. Swift `session.addTool(_:)` takes Apple FoundationModels `Tool` types (`Sources/Uzu/Tool.swift`),
  automatic multi-turn tool execution with `tool_turn_limit`. Capabilities per model (supports_tools,
  multiple_tool_calls). Server endpoint does not document tools.
- Streaming: yes, `replyWithStream` yields cumulative replies with stats; TTS stream type exists but unused.
- KV/prompt caching: unchanged prefix reused within a live ChatSession (#792 body says so). `chatInstance` shares
  loaded weights across sessions. No cross-session/disk prefix cache (#792 open).
- Speculative decoding: DFlash / Weaver tree speculation plus n-gram (`crates/uzu-engine/src/speculators/`, recent
  "Ngram interleaved layout" #1368). Big speculators ship only with specific checkpoints (9B Dash/Ambient, 27B,
  Muse-Glimmer). Independent bench says DFlash is gated to M5, which fits the M5 target.
- In-process library: yes (Swift package, xcframework, uniffi). Also a localhost OpenAI-compatible server.
- Network and telemetry (source read, not binary):
  - `EngineConfig.default` has `use_mirai_registry = true`. On engine creation it POSTs to
    `https://sdk.trymirai.com/api/v1/fetch/models` with device `os_name`, `cpu_name`, `memory_total`, backend
    id/version (`crates/legacy/uzu/src/registry/mirai/request.rs`, `registry.rs:24`). Optional bearer
    `MIRAI_API_KEY`. Disable with `with_use_mirai_registry(false)` / `with_base_path(nil)` and load via
    `model_by_path`.
  - Model downloads from assets.trymirai.com and huggingface.co; background URLSession download manager.
  - Cloud provider backends (OpenAI, Anthropic, Gemini, xAI, Baseten, OpenRouter, Ollama, LM Studio) are compiled in
    but only used when keys or flags are set.
  - No analytics/telemetry SDK found (grep: telemetry, analytics, sentry, posthog, segment, mixpanel). No licence key.
  - `measure_energy = true` by default samples IOReport (private framework) during sessions.
- App Store risk: `crates/legacy/kanka/src/lib.rs` is literally "obfuscated dlsym bindings for private Apple
  frameworks" (IOReport, IOHIDEventSystemClient), names hidden with `obfstr`. Metal private selectors
  `gpuCoreCount`, `supportsMXU`, `supportsMXUNarrowTileSizes`, `supportsPlacementSparse` are called unconditionally
  from `crates/uzu-engine/src/backends/metal/metal_extensions/device_extensions.rs:57-79`. Fine for Developer ID +
  notarization; a Mac App Store submission risks rejection under the private-API rule, and obfuscating private
  symbol names is the kind of thing review treats harshly. Sandbox: default cache is `~/.cache/mirai`, which in a
  sandboxed app resolves to the container. Set base_path explicitly.

## 5. Voice-specific

Nothing usable. No STT, no realtime/duplex audio, no audio-in models. TTS (Fish Audio S1-mini) existed March to July
2026 and was pulled. Blog (7 posts, latest "Towards Ambient AI" 2026-12-01) is about a computer-use agent on
Qwen3.5-9B; no voice. The "Tackling random foreign characters" post (2026-09-22) is a sampler bug (Gumbel noise
reaching infinity) that injected random Chinese/Russian tokens at temperature 1, fixed. Relevant as a warning sign
for Hindi output QA, and the Mirai-M quant keeps only ~2.5k vocabulary rows at INT8 with the rest INT4 (Ambient
card) using an unnamed calibration set; no multilingual or Hindi evaluation is published.

## 6. Verdict

Skip as a replacement. Possibly revisit as an option in a few months.

Blockers today:
1. No Gemma 4 E4B quantized checkpoint exists for uzu; the public converter yields BF16. Switching means switching
   models (Qwen3.5-4B-M or -9B-S), which reopens Hindi/Hinglish quality.
2. No logprobs on chat; the classifier would need their decision-model format or a classifier checkpoint.
3. No GBNF; JSON Schema/regex only.
4. macOS 27 minimum since 2026-12-04.
5. Private API calls with obfuscated symbol names in the shipped binary; vendor-built xcframework.
6. API marked legacy with a rewrite pending; five releases in five days.
7. Speed lead is real on decode in independent testing (about 1.5x on M1 Max), but prefill and cold TTFT were worse
   than llama.cpp there, and TTFT is what a voice turn feels.

Small proof (one afternoon, separate scratch target, Developer ID build, not the app):
- Swift CLI on the M5 16 GB, `EngineConfig.create().withUseMiraiRegistry(false).withMeasureEnergy(false)`, model
  `trymirai/Qwen3.5-4B-M` loaded by path.
- Same 20 real Hinglish voice turns with the production system prompt against llama-server + Gemma 4 E4B Q4.
- Measure: cold TTFT, warm TTFT on turn 2+ (prefix reuse), decode tok/s, RSS with Safari + Xcode open, JSON-schema
  tool output validity, and a blind read of Hindi/Hinglish quality.
- Pass bar: warm TTFT at least 30% lower, RSS no worse, Hinglish quality judged equal. Otherwise stay on llama.cpp.
- Also check: run `nm`/`strings` on the xcframework and a network-monitor session to confirm no calls beyond
  the registry when it is disabled.
