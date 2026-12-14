#include "CEar.h"
#include "vendor/sherpa-onnx-c-api.h"
#include <dlfcn.h>
#include <stdio.h>
#include <string.h>

// MARK: Speech recogniser for Indian languages (IndicConformer through sherpa-onnx, Apache-2.0)
// A NeMo CTC model run by the same libsherpa-onnx-c-api the voice print uses. The function
// pointers take their types from the vendored header, so a signature that does not match the
// pinned library is a compile error, not a crash.

static void *ctc_lib;
static const SherpaOnnxOfflineRecognizer *recognizer;
static __typeof__(SherpaOnnxCreateOfflineRecognizer) *p_create;
static __typeof__(SherpaOnnxDestroyOfflineRecognizer) *p_destroy;
static __typeof__(SherpaOnnxCreateOfflineStream) *p_stream;
static __typeof__(SherpaOnnxDestroyOfflineStream) *p_destroy_stream;
static __typeof__(SherpaOnnxAcceptWaveformOffline) *p_accept;
static __typeof__(SherpaOnnxDecodeOfflineStream) *p_decode;
static __typeof__(SherpaOnnxGetOfflineStreamResult) *p_result;
static __typeof__(SherpaOnnxDestroyOfflineRecognizerResult) *p_free_result;

static int ctc_fail(char *error, int size, const char *what, const char *detail) {
    if (error && size > 0) snprintf(error, (size_t)size, "%s%s%s", what, detail ? ": " : "", detail ? detail : "");
    return -1;
}

int ear_ctc_load(const char *lib_dir, const char *model_path, const char *tokens_path, char *error, int error_size) {
    if (recognizer) return 0;
    char path[2048];
    snprintf(path, sizeof path, "%s/libsherpa-onnx-c-api.dylib", lib_dir);
    if (!ctc_lib) ctc_lib = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (!ctc_lib) return ctc_fail(error, error_size, "cannot load the speech library", dlerror());
    p_create = dlsym(ctc_lib, "SherpaOnnxCreateOfflineRecognizer");
    p_destroy = dlsym(ctc_lib, "SherpaOnnxDestroyOfflineRecognizer");
    p_stream = dlsym(ctc_lib, "SherpaOnnxCreateOfflineStream");
    p_destroy_stream = dlsym(ctc_lib, "SherpaOnnxDestroyOfflineStream");
    p_accept = dlsym(ctc_lib, "SherpaOnnxAcceptWaveformOffline");
    p_decode = dlsym(ctc_lib, "SherpaOnnxDecodeOfflineStream");
    p_result = dlsym(ctc_lib, "SherpaOnnxGetOfflineStreamResult");
    p_free_result = dlsym(ctc_lib, "SherpaOnnxDestroyOfflineRecognizerResult");
    if (!p_create || !p_destroy || !p_stream || !p_destroy_stream || !p_accept || !p_decode || !p_result || !p_free_result)
        return ctc_fail(error, error_size, "the speech library is not the expected version", NULL);

    // Zero means "the library's default" throughout the C API: 16 kHz, 80 mel bands, greedy
    // search, CPU. The NeMo front end (Hann, Slaney mel, per-feature normalisation) follows
    // from nemo_ctc and the model's own metadata.
    SherpaOnnxOfflineRecognizerConfig config;
    memset(&config, 0, sizeof config);
    config.feat_config.sample_rate = 16000;
    config.feat_config.feature_dim = 80;
    config.model_config.nemo_ctc.model = model_path;
    config.model_config.tokens = tokens_path;
    config.model_config.num_threads = 2;
    config.model_config.provider = "cpu";
    config.decoding_method = "greedy_search";
    recognizer = p_create(&config);
    if (!recognizer) return ctc_fail(error, error_size, "cannot open the model", model_path);
    return 0;
}

int ear_ctc_run(const float *pcm, int count, char *out, int out_size) {
    if (!recognizer) return ctc_fail(out, out_size, "not loaded", NULL);
    const SherpaOnnxOfflineStream *stream = p_stream(recognizer);
    if (!stream) return ctc_fail(out, out_size, "recognition failed", "no stream");
    p_accept(stream, 16000, pcm, count);
    p_decode(recognizer, stream);
    const SherpaOnnxOfflineRecognizerResult *result = p_result(stream);
    snprintf(out, (size_t)out_size, "%s", result && result->text ? result->text : "");
    if (result) p_free_result(result);
    p_destroy_stream(stream);
    return (int)strlen(out);
}

void ear_ctc_unload(void) {
    if (recognizer) p_destroy(recognizer);
    recognizer = NULL;
}
