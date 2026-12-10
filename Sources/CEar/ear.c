#include "CEar.h"
#include "vendor/transcribe.h"
#include <dlfcn.h>
#include <stdio.h>
#include <string.h>

// MARK: Speech recogniser (transcribe.cpp, MIT)

static void *asr_lib;
static struct transcribe_session *asr_session;
static transcribe_status (*p_init_backends_default)(void);
static transcribe_status (*p_open)(const char *, const struct transcribe_model_load_params *, const struct transcribe_session_params *, struct transcribe_session **);
static void (*p_close)(struct transcribe_session *);
static void (*p_run_params_init)(struct transcribe_run_params *);
static transcribe_status (*p_run)(struct transcribe_session *, const float *, int, const struct transcribe_run_params *);
static const char *(*p_full_text)(const struct transcribe_session *);
static const char *(*p_status_string)(int);

static int fail(char *error, int size, const char *what, const char *detail) {
    if (error && size > 0) snprintf(error, (size_t)size, "%s%s%s", what, detail ? ": " : "", detail ? detail : "");
    return -1;
}

int ear_asr_load(const char *lib_dir, const char *model_path, char *error, int error_size) {
    if (asr_session) return 0;
    char path[2048];
    snprintf(path, sizeof path, "%s/libtranscribe.dylib", lib_dir);
    if (!asr_lib) asr_lib = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (!asr_lib) return fail(error, error_size, "cannot load the recogniser", dlerror());
    p_init_backends_default = dlsym(asr_lib, "transcribe_init_backends_default");
    p_open = dlsym(asr_lib, "transcribe_open");
    p_close = dlsym(asr_lib, "transcribe_close");
    p_run_params_init = dlsym(asr_lib, "transcribe_run_params_init");
    p_run = dlsym(asr_lib, "transcribe_run");
    p_full_text = dlsym(asr_lib, "transcribe_full_text");
    p_status_string = dlsym(asr_lib, "transcribe_status_string");
    if (!p_init_backends_default || !p_open || !p_close || !p_run_params_init || !p_run || !p_full_text || !p_status_string)
        return fail(error, error_size, "the recogniser library is not the expected version", NULL);
    transcribe_status st = p_init_backends_default();
    if (st != TRANSCRIBE_OK) return fail(error, error_size, "no compute backend", p_status_string(st));
    st = p_open(model_path, NULL, NULL, &asr_session);
    if (st != TRANSCRIBE_OK) { asr_session = NULL; return fail(error, error_size, "cannot open the model", p_status_string(st)); }
    return 0;
}

int ear_asr_run(const float *pcm, int count, const char *language, const char *const *vocabulary, int vocabulary_count, char *out, int out_size) {
    if (!asr_session) return fail(out, out_size, "not loaded", NULL);
    struct transcribe_run_params params;
    p_run_params_init(&params);
    params.language = language;
    params.vocabulary = vocabulary;
    params.n_vocabulary = vocabulary_count;
    transcribe_status st = p_run(asr_session, pcm, count, &params);
    if (st != TRANSCRIBE_OK) return fail(out, out_size, "recognition failed", p_status_string(st));
    const char *text = p_full_text(asr_session);
    snprintf(out, (size_t)out_size, "%s", text ? text : "");
    return (int)strlen(out);
}

void ear_asr_unload(void) {
    if (asr_session) p_close(asr_session);
    asr_session = NULL;
}

// MARK: Voice print (sherpa-onnx, Apache-2.0)
// Declarations from k2-fsa/sherpa-onnx @ v2.0.3, sherpa-onnx/c-api/c-api.h, licence Apache-2.0.

typedef struct SherpaOnnxSpeakerEmbeddingExtractorConfig {
    const char *model;
    int32_t num_threads;
    int32_t debug;
    const char *provider;
} SherpaOnnxSpeakerEmbeddingExtractorConfig;

static void *print_lib;
static const void *extractor;
static const void *(*p_create)(const SherpaOnnxSpeakerEmbeddingExtractorConfig *);
static void (*p_destroy)(const void *);
static int32_t (*p_dim)(const void *);
static const void *(*p_stream)(const void *);
static int32_t (*p_ready)(const void *, const void *);
static const float *(*p_compute)(const void *, const void *);
static void (*p_free_embedding)(const float *);
static void (*p_accept)(const void *, int32_t, const float *, int32_t);
static void (*p_finished)(const void *);
static void (*p_destroy_stream)(const void *);

int ear_print_load(const char *lib_dir, const char *model_path, char *error, int error_size) {
    if (extractor) return 0;
    char path[2048];
    snprintf(path, sizeof path, "%s/libsherpa-onnx-c-api.dylib", lib_dir);
    if (!print_lib) print_lib = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (!print_lib) return fail(error, error_size, "cannot load the voice print library", dlerror());
    p_create = dlsym(print_lib, "SherpaOnnxCreateSpeakerEmbeddingExtractor");
    p_destroy = dlsym(print_lib, "SherpaOnnxDestroySpeakerEmbeddingExtractor");
    p_dim = dlsym(print_lib, "SherpaOnnxSpeakerEmbeddingExtractorDim");
    p_stream = dlsym(print_lib, "SherpaOnnxSpeakerEmbeddingExtractorCreateStream");
    p_ready = dlsym(print_lib, "SherpaOnnxSpeakerEmbeddingExtractorIsReady");
    p_compute = dlsym(print_lib, "SherpaOnnxSpeakerEmbeddingExtractorComputeEmbedding");
    p_free_embedding = dlsym(print_lib, "SherpaOnnxSpeakerEmbeddingExtractorDestroyEmbedding");
    p_accept = dlsym(print_lib, "SherpaOnnxOnlineStreamAcceptWaveform");
    p_finished = dlsym(print_lib, "SherpaOnnxOnlineStreamInputFinished");
    p_destroy_stream = dlsym(print_lib, "SherpaOnnxDestroyOnlineStream");
    if (!p_create || !p_destroy || !p_dim || !p_stream || !p_ready || !p_compute || !p_free_embedding || !p_accept || !p_finished || !p_destroy_stream)
        return fail(error, error_size, "the voice print library is not the expected version", NULL);
    SherpaOnnxSpeakerEmbeddingExtractorConfig config = { model_path, 2, 0, "cpu" };
    extractor = p_create(&config);
    if (!extractor) return fail(error, error_size, "cannot open the speaker model", NULL);
    return 0;
}

int ear_print_embed(const float *pcm, int count, float *out, int out_size) {
    if (!extractor) return -1;
    const void *stream = p_stream(extractor);
    if (!stream) return -1;
    p_accept(stream, 16000, pcm, count);
    p_finished(stream);
    int dim = -1;
    if (p_ready(extractor, stream)) {
        const float *v = p_compute(extractor, stream);
        dim = p_dim(extractor);
        if (v && dim <= out_size) memcpy(out, v, sizeof(float) * (size_t)dim); else dim = -1;
        if (v) p_free_embedding(v);
    }
    p_destroy_stream(stream);
    return dim;
}

void ear_print_unload(void) {
    if (extractor) p_destroy(extractor);
    extractor = NULL;
}
