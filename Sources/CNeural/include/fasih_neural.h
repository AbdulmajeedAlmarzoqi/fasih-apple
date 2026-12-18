// CNeural: Fasih's runner for its optional neural voices (Fasih 2.2): an acoustic model (MixerTTS or FastPitch, text
// ids -> mel spectrogram) and a vocoder (Vocos, mel -> sound), both nipponjo's ONNX models, downloaded by the user.
//
// fn_voice is the port of upstream Fasih's neural_host.c (Riad Assoum, PlanetBlindTech), with its request loop turned
// into a call that gives its sound to a callback: the vocoder runs in blocks of 32, 64, 128, then 256 frames with 32
// frames of context on each side; sound is held back at the start until what is ready outlasts 1.3x the projected
// time of the rest; Sonic (upstream: WSOLA) speeds speech beyond what the model's pace does well (tempo 1.5 to 4)
// without changing its pitch; a look-ahead limiter keeps peaks under 97% of full scale; the trailing silence is trimmed. What it adds: the
// models run here with Accelerate instead of ONNX Runtime (nn.h), and the sound can be resampled to another rate (the
// speech extension's 24 kHz).
//
// A voice is not safe to use from two threads at once; each speak call runs on the caller's thread.
#ifndef FASIH_NEURAL_H
#define FASIH_NEURAL_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct fn_voice fn_voice;

/// One request, as neural_host's 'S' message: pace (the model's own speed, 1 = normal), speaker (0..3 for the Arabic
/// models), pitch_mul / pitch_add (the model's pitch inputs), denoise (the vocoder's denoiser, 0.025 in Fasih), gain
/// (linear; the speaker's measured gain and the volume), tempo (Sonic, or upstream's WSOLA, used above 1.01 and below 4).
typedef struct {
    float pace;
    int32_t speaker;
    float pitch_mul;
    float pitch_add;
    float denoise;
    float gain;
    float tempo;
    /// 0: the vocoder's own rate; otherwise the sound is resampled to this rate (windowed sinc).
    int32_t out_rate;
    /// Tests only: the vocoder made this many times slower (upstream's FASIH_NEURAL_SLOW), above 1.
    float slow;
} fn_params;

/// Sound for the caller: 16-bit mono samples. Return nonzero to stop (the request then ends at the next block).
typedef int (*fn_audio_fn)(void *ctx, const int16_t *samples, int32_t count);
/// Asked before every block (and before the acoustic model runs): nonzero stops the request, as upstream's 'C'.
typedef int (*fn_stop_fn)(void *ctx);

typedef struct {
    double acoustic_seconds;      // the acoustic model's run
    double vocoder_seconds;       // the vocoder's runs, all blocks
    double first_audio_seconds;   // from the call to the first sound given to the callback (-1: none)
    double total_seconds;
    int64_t frames;               // mel frames
    int64_t samples;              // samples given to the callback
} fn_stats;

/// Opens a voice: the acoustic model and the vocoder (.onnx, or prepared with fn_prepare_model), the vocoder's hop
/// (256 for 22 kHz Vocos, 512 for 44 kHz) and sample rate. NULL on failure, with the reason in err.
fn_voice *fn_voice_open(const char *model, const char *vocoder, int32_t hop, int32_t sample_rate, char *err, size_t errlen);
void fn_voice_close(fn_voice *v);
/// Fasih: the speed beyond the model's pace changed by Sonic, as Fasih's own voices change theirs (the default), or, with
/// `on`, by upstream's WSOLA (for the tests that compare with upstream's neural_host sample for sample). Takes effect at
/// the next request.
void fn_voice_use_upstream(fn_voice *v, int on);
int32_t fn_voice_sample_rate(const fn_voice *v);
/// Bytes of weights used where they lie in the mapped files, and bytes copied into memory (an unprepared model's).
void fn_voice_weights(const fn_voice *v, uint64_t *mapped, uint64_t *copied);
/// The reason the last call failed.
const char *fn_voice_error(const fn_voice *v);

/// Runs both models once on a short input, so the first sentence does not pay for reading their weights from flash.
int fn_voice_warm(fn_voice *v);

/// Speaks token ids: 0 when done, 1 when stopped (stop or audio asked for it), -1 on failure (fn_voice_error). stop
/// may be NULL; it is asked at every block: a few hundredths of a second of sound at first, then about 3 seconds
/// (256 frames), which the vocoder makes in a few hundredths of a second.
int fn_voice_speak(fn_voice *v, const int64_t *ids, int32_t count, const fn_params *params, fn_audio_fn audio,
                   fn_stop_fn stop, void *ctx, fn_stats *stats);

/// The acoustic model alone: mel [80, frames] (malloc'd; free it with fn_free). For tests and comparisons.
int fn_voice_mel(fn_voice *v, const int64_t *ids, int32_t count, const fn_params *params, float **mel, int64_t *frames);
/// The vocoder alone on a mel [80, frames]: samples (malloc'd), before any gain, trim or limiter.
int fn_voice_vocode(fn_voice *v, const float *mel, int64_t frames, float denoise, float **wave, int64_t *count);
void fn_free(void *p);

/// Writes the prepared copy of an .onnx model (atomically: dst.part, then renamed). sha256 (32 bytes, may be NULL)
/// is the source file's, kept in the header. 0 on success.
int fn_prepare_model(const char *src, const char *dst, const uint8_t *sha256, char *err, size_t errlen);
/// Whether a model (.onnx or prepared) loads: every operator, attribute and type in it is one this runner supports.
/// 1 if so; else 0, with the reason in err.
int fn_model_check(const char *path, char *err, size_t errlen);
/// Whether a file is a prepared model; its source's SHA-256 and size when it is.
int fn_prepared_info(const char *path, uint8_t sha256[32], uint64_t *source_size);

/// Any model the runner supports, for tests: its inputs by position, its outputs malloc'd (free with fn_free).
typedef struct nn_model fn_model;
typedef struct {
    int32_t type;          // ONNX element type: 1 float, 6 int32, 7 int64, 9 bool
    int32_t rank;
    int64_t dims[8];
    void *data;
} fn_tensor;
fn_model *fn_model_open(const char *path, char *err, size_t errlen);
void fn_model_close(fn_model *m);
int32_t fn_model_inputs(const fn_model *m);
int32_t fn_model_outputs(const fn_model *m);
const char *fn_model_input_name(const fn_model *m, int32_t i);
const char *fn_model_output_name(const fn_model *m, int32_t i);
/// 0 on success; outputs[k].data is malloc'd. On failure, the reason is fn_model_error's.
int fn_model_run(fn_model *m, const fn_tensor *inputs, fn_tensor *outputs);
const char *fn_model_error(const fn_model *m);

/// A streaming windowed-sinc resampler (Kaiser window, about 80 dB): float in, float out.
typedef struct fn_resampler fn_resampler;
fn_resampler *fn_resampler_new(int32_t in_rate, int32_t out_rate);
void fn_resampler_free(fn_resampler *r);
void fn_resampler_reset(fn_resampler *r);
/// Takes n samples; writes at most cap samples to out and returns how many. flush: the input has ended.
int64_t fn_resampler_run(fn_resampler *r, const float *in, int64_t n, float *out, int64_t cap, int flush);
/// The most samples a call with n input samples can give.
int64_t fn_resampler_max_out(const fn_resampler *r, int64_t n);

#ifdef __cplusplus
}
#endif

#endif
