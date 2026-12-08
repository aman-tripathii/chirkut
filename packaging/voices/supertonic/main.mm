// Chirkut's helper for the Supertonic 3 voices. No Python: ONNX Runtime (MIT) runs the model.
// Adapted from supertone-inc/supertonic @ 1e9799e, swift/Sources/Helper.swift, licence MIT.
//
// Reads one JSON request per line from stdin: {"id", "text", "lang", "voice", "steps", "speed"}.
// Answers on stdout: one JSON line {"id", "bytes", "error"?}, then that many bytes of 44.1 kHz mono
// float32. Ends when stdin closes, so it never outlives Chirkut.
#import <Foundation/Foundation.h>
#include <onnxruntime_cxx_api.h>
#include <iostream>
#include <map>
#include <random>
#include <string>
#include <vector>

using Floats = std::vector<float>;
using Shape = std::vector<int64_t>;

static FILE *answers;

static void answer(NSString *name, const Floats &sound, NSString *error = nil) {
    NSMutableDictionary *header = [@{@"id": name, @"bytes": @(sound.size() * 4)} mutableCopy];
    if (error) header[@"error"] = error;
    NSData *line = [NSJSONSerialization dataWithJSONObject:header options:0 error:nil];
    fwrite(line.bytes, 1, line.length, answers);
    fputc('\n', answers);
    fwrite(sound.data(), 4, sound.size(), answers);
    fflush(answers);
}

static id json(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path];
    id object = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (!object) throw std::runtime_error("cannot read " + std::string(path.UTF8String));
    return object;
}

static void flatten(id value, Floats &out) {
    if ([value isKindOfClass:NSArray.class]) { for (id part in (NSArray *)value) flatten(part, out); } else out.push_back([value floatValue]);
}

struct Tensor { Floats data; Shape shape; };

struct Voice { Tensor ttl, dp; };

class Speaker {
    Ort::Env env{ORT_LOGGING_LEVEL_ERROR, "chirkut-voice"};
    Ort::SessionOptions options;
    Ort::MemoryInfo memory = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
    std::unique_ptr<Ort::Session> duration, encoder, estimator, vocoder;
    NSString *folder;
    NSArray<NSNumber *> *indexer;
    std::map<std::string, Voice> voices;
    std::mt19937 random{std::random_device{}()};
    int rate, chunk, latent;

    std::unique_ptr<Ort::Session> open(NSString *name) { return std::make_unique<Ort::Session>(env, [folder stringByAppendingFormat:@"/onnx/%@.onnx", name].fileSystemRepresentation, options); }
    Ort::Value value(Tensor &t) { return Ort::Value::CreateTensor<float>(memory, t.data.data(), t.data.size(), t.shape.data(), t.shape.size()); }

    static Tensor run(Ort::Session &session, std::vector<const char *> names, std::vector<Ort::Value> &inputs, const char *output) {
        auto result = session.Run(Ort::RunOptions{nullptr}, names.data(), inputs.data(), inputs.size(), &output, 1);
        auto info = result[0].GetTensorTypeAndShapeInfo();
        const float *data = result[0].GetTensorData<float>();
        return {Floats(data, data + info.GetElementCount()), info.GetShape()};
    }

    Voice &voice(const std::string &name) {
        auto found = voices.find(name);
        if (found != voices.end()) return found->second;
        NSDictionary *style = json([folder stringByAppendingFormat:@"/voice_styles/%s.json", name.c_str()]);
        auto part = [](NSDictionary *from) { Tensor t; flatten(from[@"data"], t.data); for (NSNumber *n in from[@"dims"]) t.shape.push_back(n.longLongValue); return t; };
        return voices[name] = Voice{part(style[@"style_ttl"]), part(style[@"style_dp"])};
    }

public:
    explicit Speaker(NSString *folder) : folder(folder) {
        env.DisableTelemetryEvents();
        options.SetIntraOpNumThreads(4);
        // Threads must sleep between sentences, not spin.
        options.AddConfigEntry("session.intra_op.allow_spinning", "0");
        NSDictionary *config = json([folder stringByAppendingString:@"/onnx/tts.json"]);
        rate = [config[@"ae"][@"sample_rate"] intValue];
        int compress = [config[@"ttl"][@"chunk_compress_factor"] intValue];
        chunk = [config[@"ae"][@"base_chunk_size"] intValue] * compress;
        latent = [config[@"ttl"][@"latent_dim"] intValue] * compress;
        indexer = json([folder stringByAppendingString:@"/onnx/unicode_indexer.json"]);
        duration = open(@"duration_predictor"); encoder = open(@"text_encoder"); estimator = open(@"vector_estimator"); vocoder = open(@"vocoder");
    }

    /// `text` is already cleaned and decomposed (SupertonicText.swift).
    Floats say(NSString *text, NSString *language, const std::string &name, int steps, float speed) {
        Voice &style = voice(name);
        NSString *tagged = [NSString stringWithFormat:@"<%@>%@</%@>", language, text, language];
        NSData *scalars = [tagged dataUsingEncoding:NSUTF32LittleEndianStringEncoding];
        const uint32_t *points = (const uint32_t *)scalars.bytes;
        int64_t count = scalars.length / 4;
        std::vector<int64_t> ids(count);
        for (int64_t i = 0; i < count; i++) ids[i] = points[i] < indexer.count ? indexer[points[i]].longLongValue : -1;
        Shape idShape{1, count};
        Tensor textMask{Floats(count, 1), {1, 1, count}};
        auto idValue = [&] { return Ort::Value::CreateTensor<int64_t>(memory, ids.data(), ids.size(), idShape.data(), 2); };

        std::vector<Ort::Value> in;
        in.push_back(idValue()); in.push_back(value(style.dp)); in.push_back(value(textMask));
        float seconds = run(*duration, {"text_ids", "style_dp", "text_mask"}, in, "duration").data.at(0) / speed;
        in.clear();
        in.push_back(idValue()); in.push_back(value(style.ttl)); in.push_back(value(textMask));
        Tensor text_emb = run(*encoder, {"text_ids", "style_ttl", "text_mask"}, in, "text_emb");

        int64_t samples = int64_t(seconds * rate), length = (samples + chunk - 1) / chunk;
        Tensor x{Floats(latent * length), {1, latent, length}}, mask{Floats(length, 1), {1, 1, length}}, total{{float(steps)}, {1}}, current{{0}, {1}};
        std::normal_distribution<float> noise;
        for (float &v : x.data) v = noise(random);
        for (int step = 0; step < steps; step++) {
            current.data[0] = step;
            in.clear();
            in.push_back(value(x)); in.push_back(value(text_emb)); in.push_back(value(style.ttl)); in.push_back(value(mask)); in.push_back(value(textMask)); in.push_back(value(current)); in.push_back(value(total));
            x = run(*estimator, {"noisy_latent", "text_emb", "style_ttl", "latent_mask", "text_mask", "current_step", "total_step"}, in, "denoised_latent");
        }
        in.clear();
        in.push_back(value(x));
        Floats sound = run(*vocoder, {"latent"}, in, "wav_tts").data;
        sound.resize(std::min<size_t>(sound.size(), samples));
        return sound;
    }
};

int main(int argc, char **argv) {
    @autoreleasepool {
        // Libraries print; keep the real stdout for answers only.
        answers = fdopen(dup(1), "wb");
        dup2(2, 1);
        if (argc < 2) return 64;
        // Microsoft's build reports usage to Microsoft unless this is set before the library starts.
        if (!getenv("ORT_DISABLE_TELEMETRY")) return 78;
        try {
            Speaker speaker([NSFileManager.defaultManager stringWithFileSystemRepresentation:argv[1] length:strlen(argv[1])]);
            speaker.say(@"Hello there.", @"en", "M1", 2, 1); // the first run is slow; get it over with
            answer(@"ready", {});
            std::string line;
            while (std::getline(std::cin, line)) {
                @autoreleasepool {
                    NSDictionary *request = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:line.data() length:line.size()] options:0 error:nil];
                    if (!request[@"id"]) continue;
                    try {
                        answer(request[@"id"], speaker.say(request[@"text"], request[@"lang"], [request[@"voice"] UTF8String], [request[@"steps"] intValue], [request[@"speed"] floatValue]));
                    } catch (const std::exception &problem) { answer(request[@"id"], {}, @(problem.what())); }
                }
            }
        } catch (const std::exception &problem) { fprintf(stderr, "%s\n", problem.what()); return 1; }
    }
    return 0;
}
