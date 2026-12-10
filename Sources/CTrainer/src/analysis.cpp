// WORLD analysis as pyworld 0.3.5 calls it, and the features of the original trainer's scripts/feats.py,
// scripts/feats2.py and scripts/sptk_lite.py (Riad Assoum, Fasih, GPL-3.0).
#include "CTrainer.h"
#pragma clang fp contract(off)   // numpy rounds every operation: no fused multiply-adds
#include "numpy_sum.hpp"

#include <Accelerate/Accelerate.h>
#include <cmath>
#include <vector>

#include "world/cheaptrick.h"
#include "world/d4c.h"
#include "world/dio.h"
#include "world/harvest.h"
#include "world/stonemask.h"

namespace {

std::vector<double *> rows(double *data, int frames, int bins) {
    std::vector<double *> r(frames);
    for (int i = 0; i < frames; i++) r[i] = data + (size_t)i * bins;
    return r;
}

}  // namespace

extern "C" int ctr_world_frames(int fs, int n, double frame_period_ms) { return GetSamplesForHarvest(fs, n, frame_period_ms); }

int ctr_cheaptrick_fft_size(int fs) {
    CheapTrickOption option;
    InitializeCheapTrickOption(fs, &option);   // q1 -0.15, f0 floor 71 Hz: pyworld's defaults
    return option.fft_size;
}

void ctr_harvest(const double *x, int n, int fs, double f0_floor, double f0_ceil, double frame_period_ms,
                 double *t, double *f0) {
    HarvestOption option;
    InitializeHarvestOption(&option);
    option.frame_period = frame_period_ms;
    option.f0_floor = f0_floor;
    option.f0_ceil = f0_ceil;
    Harvest(x, n, fs, &option, t, f0);
}

void ctr_dio_stonemask(const double *x, int n, int fs, double frame_period_ms, double *t, double *f0) {
    DioOption option;
    InitializeDioOption(&option);   // 71–800 Hz, 2 channels per octave, speed 1, allowed range 0.1: pyworld's defaults
    option.frame_period = frame_period_ms;
    int frames = GetSamplesForDIO(fs, n, frame_period_ms);
    std::vector<double> raw(frames);
    Dio(x, n, fs, &option, t, raw.data());
    StoneMask(x, n, fs, t, raw.data(), frames, f0);
}

void ctr_cheaptrick(const double *x, int n, int fs, const double *t, const double *f0, int frames, double *sp) {
    CheapTrickOption option;
    InitializeCheapTrickOption(fs, &option);
    auto r = rows(sp, frames, option.fft_size / 2 + 1);
    CheapTrick(x, n, fs, t, f0, frames, &option, r.data());
}

void ctr_d4c(const double *x, int n, int fs, const double *t, const double *f0, int frames, double *ap) {
    D4COption option;
    InitializeD4COption(&option);   // threshold 0.85
    int fft_size = ctr_cheaptrick_fft_size(fs);
    auto r = rows(ap, frames, fft_size / 2 + 1);
    D4C(x, n, fs, t, f0, frames, fft_size, &option, r.data());
}

// sptk_lite.sp2mc: c = irfft(log P); c[0] /= 2; the first bins values warped to the mel scale by SPTK's freqt.
template <class T>
static void sp2mc(const double *sp, int frames, int bins, int order, double alpha, T *mc) {
    const int N = 2 * (bins - 1), H = N / 2;
    vDSP_Length log2n = 0;
    while ((1 << log2n) < N) log2n++;
    FFTSetupD setup = vDSP_create_fftsetupD(log2n, kFFTRadix2);
    std::vector<double> re(H), im(H), c(N), g(order + 1), d(order + 1);
    const double b = 1.0 - alpha * alpha, scale = 1.0 / N;   // N is a power of two: the scaling is exact
    for (int f = 0; f < frames; f++) {
        const double *p = sp + (size_t)f * bins;
        // vDSP's packed real format: DC and Nyquist in the first element; the inverse gives N times numpy's irfft
        re[0] = std::log(p[0]);
        im[0] = std::log(p[H]);
        for (int k = 1; k < H; k++) { re[k] = std::log(p[k]); im[k] = 0.0; }
        DSPDoubleSplitComplex z = {re.data(), im.data()};
        vDSP_fft_zripD(setup, &z, 1, log2n, kFFTDirection_Inverse);
        vDSP_ztocD(&z, 1, reinterpret_cast<DSPDoubleComplex *>(c.data()), 2, H);
        for (int k = 0; k < N; k++) c[k] *= scale;
        c[0] /= 2.0;
        std::fill(g.begin(), g.end(), 0.0);
        for (int i = bins - 1; i >= 0; i--) {
            d = g;
            g[0] = c[i] + alpha * d[0];
            if (order >= 1) g[1] = b * d[0] + alpha * d[1];
            for (int j = 2; j <= order; j++) g[j] = d[j - 1] + alpha * (d[j] - g[j - 1]);
        }
        T *out = mc + (size_t)f * (order + 1);
        for (int j = 0; j <= order; j++) out[j] = (T)g[j];
    }
    vDSP_destroy_fftsetupD(setup);
}

void ctr_sp2mc(const double *sp, int frames, int bins, int order, double alpha, float *mc) { sp2mc(sp, frames, bins, order, alpha, mc); }

void ctr_sp2mc_f64(const double *sp, int frames, int bins, int order, double alpha, double *mc) { sp2mc(sp, frames, bins, order, alpha, mc); }

void ctr_band_aperiodicity(const double *ap, int frames, int bins, int fs, float *bap) {
    static const double bands[8] = {0, 1000, 2000, 4000, 6000, 8000, 10000, 12000};
    const double nyquist = fs / 2.0;
    // np.linspace(0, fs/2, bins): k * step, the last one exactly fs/2
    const double step = nyquist / (bins - 1);
    std::vector<double> freqs(bins);
    for (int k = 0; k < bins; k++) freqs[k] = k * step;
    freqs[bins - 1] = nyquist;
    std::vector<int> lo(7), count(7);
    for (int b = 0; b < 7; b++) {
        int first = -1, n = 0;
        for (int k = 0; k < bins; k++) {
            bool in = freqs[k] >= bands[b] && (bands[b + 1] < nyquist ? freqs[k] < bands[b + 1] : freqs[k] <= bands[b + 1]);
            if (in) { if (first < 0) first = k; n++; }
        }
        lo[b] = first; count[b] = n;
    }
    for (int f = 0; f < frames; f++) {
        const double *a = ap + (size_t)f * bins;
        for (int b = 0; b < 7; b++) {
            // ap[:, mask] is a column-ordered copy, so numpy's mean(1) adds the band's bins one after another
            double sum = 0;
            for (int k = 0; k < count[b]; k++) sum += a[lo[b] + k];
            double mean = sum / count[b];
            double v = mean * mean;
            v = std::fmin(std::fmax(v, 1e-10), 1.0);
            bap[(size_t)f * 7 + b] = (float)(10 * std::log10(v));
        }
    }
}

void ctr_log_f0(const double *f0, int frames, float *lf0) {
    for (int i = 0; i < frames; i++)
        lf0[i] = f0[i] > 0 ? (float)std::log(std::fmax(f0[i], 1e-3)) : -1e10f;
}
