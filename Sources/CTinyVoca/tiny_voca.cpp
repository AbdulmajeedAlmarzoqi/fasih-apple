// In-process counterpart of Riad Assoum's tiny_host.c. No model can load a custom operator or an external data file.
#include "tiny_voca.h"
#include <onnxruntime/onnxruntime_cxx_api.h>
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdlib>
#include <fstream>
#include <mutex>
#include <vector>

namespace {
Ort::Env &environment() {
    static Ort::Env env(ORT_LOGGING_LEVEL_ERROR, "Tiny-voca");
    return env;
}
const char *const fields[] = {"tokens", "stress", "voice", "speed", "pitch_shift", "pitch_range"};
}

struct FTinyModel {
    Ort::Session session{nullptr};
    std::vector<const char *> names;
    std::vector<int> fieldsUsed;
    std::vector<size_t> ranks;
    std::string output;
    std::mutex lock;
    Ort::RunOptions run{nullptr};

    FTinyModel(const char *path, int threads) {
        Ort::SessionOptions opts;
        opts.SetIntraOpNumThreads(std::clamp(threads, 1, 4)).SetInterOpNumThreads(1);
        opts.SetGraphOptimizationLevel(GraphOptimizationLevel::ORT_ENABLE_ALL);
        opts.AddConfigEntry("session.intra_op.allow_spinning", "0");
        opts.DisableCpuMemArena();
        // Open as a self-contained byte array, with no base directory for external tensors.
        std::ifstream file(path, std::ios::binary | std::ios::ate);
        auto size = file.tellg();
        if (size <= 0 || size > 96 * 1024 * 1024) throw std::runtime_error("model size");
        std::vector<char> bytes(static_cast<size_t>(size));
        if (!file.seekg(0).read(bytes.data(), size)) throw std::runtime_error("model read");
        session = Ort::Session(environment(), bytes.data(), bytes.size(), opts);
        Ort::AllocatorWithDefaultOptions allocator;
        if (session.GetInputCount() > 6 || !session.GetOutputCount()) throw std::runtime_error("model inputs");
        for (size_t i = 0; i < session.GetInputCount(); ++i) {
            auto name = session.GetInputNameAllocated(i, allocator);
            int k = 0;
            while (k < 6 && strcmp(fields[k], name.get())) ++k;
            auto info = session.GetInputTypeInfo(i);
            auto tensor = info.GetTensorTypeAndShapeInfo();
            size_t rank = tensor.GetDimensionsCount();
            if (k == 6 || (k < 2 ? rank != 2 : rank > 1) ||
                tensor.GetElementType() != (k < 3 ? ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64 : ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT))
                throw std::runtime_error("model signature");
            names.push_back(fields[k]);
            fieldsUsed.push_back(k);
            ranks.push_back(rank);
        }
        if (std::find(fieldsUsed.begin(), fieldsUsed.end(), 0) == fieldsUsed.end()) throw std::runtime_error("missing tokens");
        output = session.GetOutputNameAllocated(0, allocator).get();
    }
};

FTinyModel *ftiny_open(const char *path, int threads) {
    try { return new FTinyModel(path, threads); } catch (...) { return nullptr; }
}
void ftiny_close(FTinyModel *model) { delete model; }
void ftiny_stop(FTinyModel *model) {
    try {
        std::lock_guard<std::mutex> guard(model->lock);
        if (model->run) model->run.SetTerminate();
    } catch (...) {}
}

float *ftiny_run(FTinyModel *model, const int64_t *tokens, const int64_t *stress, int64_t count,
                 int64_t speaker, float speed, float shift, float range, size_t *length) {
    *length = 0;
    if (!model || count < 1 || count > 512 || !tokens || !stress || speaker < 0) return nullptr;
    try {
        auto memory = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
        int64_t dims[] = {1, count};
        float parameters[] = {speed, shift, range};
        std::vector<Ort::Value> values;
        for (size_t i = 0; i < model->names.size(); ++i) {
            int k = model->fieldsUsed[i];
            if (k < 3) {
                auto data = k == 2 ? &speaker : const_cast<int64_t *>(k ? stress : tokens);
                values.push_back(Ort::Value::CreateTensor<int64_t>(memory, data, k == 2 ? 1 : count, dims, model->ranks[i]));
            } else {
                values.push_back(Ort::Value::CreateTensor<float>(memory, parameters + k - 3, 1, dims, model->ranks[i]));
            }
        }
        const char *output = model->output.c_str();
        {
            std::lock_guard<std::mutex> guard(model->lock);
            model->run = Ort::RunOptions();
        }
        auto results = model->session.Run(model->run, model->names.data(), values.data(), values.size(), &output, 1);
        auto &value = results.front();
        auto info = value.GetTensorTypeAndShapeInfo();
        auto n = info.GetElementCount();
        if (!n || n > 24000 * 120 || info.GetElementType() != ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT) return nullptr;
        const float *src = value.GetTensorData<float>();
        if (!std::all_of(src, src + n, [](float x) { return std::isfinite(x); })) return nullptr;
        auto out = static_cast<float *>(malloc(sizeof(float) * n));
        if (!out) return nullptr;
        std::copy(src, src + n, out);
        *length = n;
        return out;
    } catch (...) { return nullptr; }
}
