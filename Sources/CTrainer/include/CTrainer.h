// CTrainer: the numerical work of Fasih's voice training (the original trainer's Python, numpy, numba and pyworld),
// in C++ with Accelerate. Each function follows the original script it names, to the same results; the order of
// floating-point sums follows numpy's where the original's results depend on it. See README.md.
#ifndef CTRAINER_H
#define CTRAINER_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// ---------------------------------------------------------------- WORLD analysis (pyworld 0.3.5's defaults)

/// Frames Harvest and DIO give for n samples at fs Hz with a frame period in ms.
int ctr_world_frames(int fs, int n, double frame_period_ms);
/// CheapTrick's and D4C's FFT size with pyworld's default f0 floor (71 Hz): 1024 at 24 kHz.
int ctr_cheaptrick_fft_size(int fs);

/// pyworld.harvest: F0 in Hz (0 when unvoiced) and the frame times in seconds, ctr_world_frames(...) of each.
void ctr_harvest(const double *x, int n, int fs, double f0_floor, double f0_ceil, double frame_period_ms,
                 double *t, double *f0);
/// pyworld.dio (71–800 Hz, 2 channels per octave, speed 1, allowed range 0.1) refined by pyworld.stonemask.
void ctr_dio_stonemask(const double *x, int n, int fs, double frame_period_ms, double *t, double *f0);
/// pyworld.cheaptrick (q1 -0.15, floor 71 Hz): power spectra, frames rows of fft_size/2+1 values.
void ctr_cheaptrick(const double *x, int n, int fs, const double *t, const double *f0, int frames, double *sp);
/// pyworld.d4c (threshold 0.85): aperiodicities, frames rows of fft_size/2+1 values.
void ctr_d4c(const double *x, int n, int fs, const double *t, const double *f0, int frames, double *ap);

// ---------------------------------------------------------------- features (scripts/feats.py, feats2.py, sptk_lite.py)

/// sptk_lite.sp2mc: rows of a power spectrum (bins = fft_size/2+1) to order+1 mel-cepstral coefficients (float32).
void ctr_sp2mc(const double *sp, int frames, int bins, int order, double alpha, float *mc);
/// feats.py's band aperiodicities in dB for bands [0, 1, 2, 4, 6, 8, 10, 12] kHz at 24 kHz: frames rows of 7.
void ctr_band_aperiodicity(const double *ap, int frames, int bins, int fs, float *bap);
/// feats.py's log F0: log(max(f0, 1e-3)) when voiced, -1e10 when not.
void ctr_log_f0(const double *f0, int frames, float *lf0);

// ---------------------------------------------------------------- alignment (scripts/align.py)

#define CTR_ALIGN_STATES 5
#define CTR_ALIGN_DIM 62

/// One utterance's accumulators (and, for the final pass, its segments), kept until added to the totals in order.
typedef struct ctr_align_utt ctr_align_utt;
/// The accumulators of a pass, utterances added in corpus order.
typedef struct ctr_align_totals ctr_align_totals;
/// One Gaussian per state of each phone (float32 means and variances), from a pass's totals.
typedef struct ctr_align_models ctr_align_models;

/// align.py's observations: the 31 mel-cepstra and their deltas 0.5 (x[t+1] - x[t-1]), edges repeated: frames × 62.
void ctr_align_observations(const float *mgc, int frames, float *obs);
/// job_init: the frames split evenly over the phones' states. NULL when the utterance has fewer frames than states.
ctr_align_utt *ctr_align_init_utterance(const float *obs, int frames, const int32_t *phones, int count);
/// job_iter: one Viterbi pass with the models; with pauses, an optional pause (phone id pau) after each word-final
/// phone (word_end). keep: also the segments, for the final pass. NULL when the utterance cannot be aligned.
ctr_align_utt *ctr_align_iterate_utterance(const ctr_align_models *models, const float *obs, int frames,
                                           const int32_t *phones, const uint8_t *word_end, int count, int32_t pau,
                                           int pauses, int keep);
/// The final pass's segments, 5 values each (phone, unit, state, start frame, end frame), units numbered from 0 in
/// order of appearance; out may be NULL to ask the count.
int ctr_align_segments(const ctr_align_utt *u, int32_t *out);
/// The utterance's Viterbi log-likelihood per frame.
double ctr_align_score(const ctr_align_utt *u);
void ctr_align_utt_free(ctr_align_utt *u);

ctr_align_totals *ctr_align_totals_new(void);
/// merge(): adds an utterance's accumulators (call in corpus order).
void ctr_align_merge(ctr_align_totals *totals, const ctr_align_utt *u);
void ctr_align_totals_free(ctr_align_totals *totals);
/// to_models: means and variances, each variance at least 1% of the global variance. phones: the number of phone ids.
ctr_align_models *ctr_align_models_new(const ctr_align_totals *totals, int phones);
void ctr_align_models_free(ctr_align_models *models);

#ifdef __cplusplus
}
#endif

#endif
