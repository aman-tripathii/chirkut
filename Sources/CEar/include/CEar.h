// A second ear for Chirkut: two speech recognisers (Qwen3-ASR through transcribe.cpp, IndicConformer
// through sherpa-onnx) and a voice print (sherpa-onnx), all loaded at run time from libraries bundled
// in the app. One caller at a time.
#ifndef CEAR_H
#define CEAR_H

#include <stdint.h>

/// Loads libtranscribe from `lib_dir` and the model; 0 on success, else a message in `error`.
int ear_asr_load(const char *lib_dir, const char *model_path, char *error, int error_size);
/// 16 kHz mono samples to text in `out`; the length written, or -1 with a message in `out`.
int ear_asr_run(const float *pcm, int count, const char *language, const char *const *vocabulary, int vocabulary_count, char *out, int out_size);
void ear_asr_unload(void);

/// Loads libsherpa-onnx-c-api from `lib_dir` and the speaker model; 0 on success.
int ear_print_load(const char *lib_dir, const char *model_path, char *error, int error_size);
/// The voice print of 16 kHz mono samples into `out`; its length, or -1.
int ear_print_embed(const float *pcm, int count, float *out, int out_size);
void ear_print_unload(void);

/// Loads libsherpa-onnx-c-api from `lib_dir` and a NeMo CTC model with its tokens (IndicConformer,
/// made by scripts/make-indic-ear.py); 0 on success, else a message in `error`.
int ear_ctc_load(const char *lib_dir, const char *model_path, const char *tokens_path, char *error, int error_size);
/// 16 kHz mono samples to text in `out`; the length written, or -1 with a message in `out`.
int ear_ctc_run(const float *pcm, int count, char *out, int out_size);
void ear_ctc_unload(void);

#endif
