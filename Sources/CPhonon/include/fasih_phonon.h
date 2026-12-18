// CPhonon: the sound of Fasih's Phonon voices (Fasih 2.23), the port of upstream's phonon_host.c (Riad Assoum,
// addon_src/phonon_host/phonon_host.c). Phonon (Gradium's model) speaks at 24 kHz in frames of 80 ms; each frame goes
// through the same chain as in upstream's host, with the same code, so the sound is the same sample for sample
// (Tests/FasihPhononTests/ChainTests.swift, against upstream's own C), but for the speed changer (below):
//   - pitch: Catmull-Rom resampling by p (p > 1 raises the pitch and shortens the sound);
//   - speed: tempo / p by Sonic, as Fasih's own voices (CSonic, RHVoice's copy), not by upstream's WSOLA (30 ms
//     frames, 20 ms above 2.5x), which is heard as a choppy voice at VoiceOver's rates; upstream's WSOLA is kept for
//     the tests that compare with upstream (fp_chain_use_upstream);
//   - silence: none before speech (10 ms kept before the onset), none after it, no pause inside longer than max_pause
//     (both ends of a long pause kept); the first 40 ms after a word go out at once;
//   - tone: a low shelf at 250 Hz, a peak at 2.5 kHz (Q 0.9) and a high shelf at 6 kHz, each within +-9 dB;
//   - level: the gain, then a look-ahead limiter (240 samples, ceiling 0.97);
//   - the hold-back (2.23): the sound is held at the start until what is ready lasts longer than what is left to make
//     will take, from the frames per letter learned so far and the steady cost of a frame (the frames after the first,
//     which carry the model's start-up, blended with what was learned; not the slowest frame); a short utterance, under
//     0.35 s, is held whole only on a computer slower than the speech, and goes once its sound has stopped for 0.1 s;
//     a computer near the speech's pace is measured on a few more frames first. With the hold off (upstream's 'H' 0,
//     the setting's default), the first sound goes as soon as it is made;
//   - the early stop: once speech was heard and 0.4 s of the model's own silence followed it, past 70% of the frames
//     expected, the model is stopped there; in Fasih's chain after 1.5 s, as Phonon pauses 0.5-0.7 s at a comma (0.4 s
//     cut a sentence's last words) and ends by itself about 0.25 s after its last word.
// What changes: the request loop over stdin/stdout became calls that give the sound to a callback; the state is a
// struct, so several voices can speak at once (upstream's host is a process per model).
//
// One chain per voice (it learns that voice's pace and this device's speed); not safe to use from two threads at once.
#ifndef FASIH_PHONON_H
#define FASIH_PHONON_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define FP_RATE 24000
/// Samples in one frame of the model (80 ms).
#define FP_FRAME 1920

typedef struct fp_chain fp_chain;

/// One request, as upstream's 'S' message: tempo (the speed, 0.25 to 8), pitch (0.5 to 2), gain (linear, 0 to 16), the
/// three tone corrections in dB (clamped to +-9), the longest pause inside a sentence in seconds (at least 0.02).
typedef struct {
    float tempo;
    float pitch;
    float gain;
    float eq_low_db;
    float eq_mid_db;
    float eq_high_db;
    float max_pause;
} fp_params;

/// Sound for the caller: 16-bit mono samples at 24 kHz. Return nonzero to stop (the model is stopped at its next frame).
typedef int (*fp_audio_fn)(void *ctx, const int16_t *samples, int64_t count);
/// The time in seconds (any origin); tests give their own.
typedef double (*fp_clock_fn)(void *ctx);
/// One line of the timing log (upstream's FASIH_PROFILE_FILE), without its newline: when the sound of a request
/// starts and why, and what a request took. Numbers only, never the text.
typedef void (*fp_log_fn)(void *ctx, const char *line);

fp_chain *fp_chain_new(void);
void fp_chain_free(fp_chain *c);
/// Tests only: the clock the hold-back reads (it is read once at fp_chain_begin, once at every frame, and once more
/// for the timing log's line when the sound starts, as upstream's host reads it).
void fp_chain_set_clock(fp_chain *c, fp_clock_fn clock, void *ctx);
/// The timing log: each line to `log` (NULL: none, the default), as upstream's host writes them to its timing log.
void fp_chain_set_log(fp_chain *c, fp_log_fn log, void *ctx);
/// Forgets what the chain learned (the voice's frames per letter, the cost of a frame): a new voice or model.
void fp_chain_forget(fp_chain *c);
/// Fasih's chain (the default): the speed changed by Sonic, as Fasih's own voices change theirs, and the early stop only
/// after 1.5 s of silence, longer than any pause inside a sentence. With `on`, upstream's (WSOLA, and the early stop at
/// 0.4 s), for the tests that compare the chain with upstream's sample for sample. Takes effect at the next request.
void fp_chain_use_upstream(fp_chain *c, int on);
/// Upstream's 'H' (2.23): 1 (upstream's host until it is told, and a new chain's), a request's sound waits until this
/// device can keep up with the rest of it, so the speech never breaks; 0, its first sound goes as soon as it is made.
/// Takes effect at the next frame.
void fp_chain_set_hold(fp_chain *c, int hold);
int fp_chain_hold(const fp_chain *c);

/// Starts a request for `text` (UTF-8, what the model is given: its letters are counted). 0, or -1 when the parameters
/// are out of range (upstream's host answers such a request with a failure) or memory ran out.
int fp_chain_begin(fp_chain *c, const fp_params *p, const char *text, fp_audio_fn audio, void *ctx);
/// One frame (or several) from the model, as it comes: 1 to go on, 0 to stop the model (the early stop, or the audio
/// callback asked to stop).
int fp_chain_frame(fp_chain *c, const float *pcm, size_t n);
/// Whether the request ended at the early stop (the model was stopped there: not a failure).
int fp_chain_ended(const fp_chain *c);
/// Whether the audio callback asked to stop (or memory ran out).
int fp_chain_failed(const fp_chain *c);
/// Frames given so far in this request, and whether any held speech (a frame louder than about -44 dBFS): a model that
/// makes only silence is told by these (FasihPhonon stops it; upstream's host has no such case).
int64_t fp_chain_frames(const fp_chain *c);
int fp_chain_heard(const fp_chain *c);
/// The model finished (or ended at the early stop): the rest of the sound, what was held back, then the limiter's last
/// 240 samples; what was learned is kept for the next request.
void fp_chain_finish(fp_chain *c);
/// The request was stopped or failed: the sound held back is dropped, as upstream drops it.
void fp_chain_abort(fp_chain *c);

/// Letters of a text, its marks (harakat, Quranic signs, combining accents), spaces and punctuation not counted
/// (upstream's `letters`).
int64_t fp_letters(const char *utf8);

#ifdef __cplusplus
}
#endif

#endif
