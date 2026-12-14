// The premium voice's unit database helpers: the original trainer's unit/build_units.py (Riad Assoum, Fasih,
// GPL-3.0): numpy's float16 rounding of the join features, and the pitch marks (pitch_marks: scipy's zero-phase
// 900 Hz low-pass, then one mark per period at the main peak while voiced, one every 5 ms while not).
#include "CTrainer.h"
#pragma clang fp contract(off)   // numpy and scipy round every operation

#include <algorithm>
#include <cmath>
#include <cstring>
#include <vector>

namespace {

// numpy's npy_floatbits_to_halfbits: round to nearest even, subnormals, infinities and NaN as numpy does
uint16_t half_bits(float value) {
    uint32_t f;
    std::memcpy(&f, &value, 4);
    uint32_t f_exp, f_sig;
    uint16_t h_sgn = (uint16_t)((f & 0x80000000u) >> 16), h_exp, h_sig;
    f_exp = f & 0x7f800000u;
    if (f_exp >= 0x47800000u) {   // overflow or NaN
        if (f_exp == 0x7f800000u) {
            f_sig = f & 0x007fffffu;
            if (f_sig != 0) {
                uint16_t ret = (uint16_t)(0x7c00u + (f_sig >> 13));
                if (ret == 0x7c00u) ret++;
                return (uint16_t)(h_sgn + ret);
            }
            return (uint16_t)(h_sgn + 0x7c00u);
        }
        return (uint16_t)(h_sgn + 0x7c00u);
    }
    if (f_exp <= 0x38000000u) {   // a subnormal half or signed zero
        if (f_exp < 0x33000000u) return h_sgn;
        f_exp >>= 23;
        f_sig = 0x00800000u + (f & 0x007fffffu);
        f_sig >>= (113 - f_exp);
        if (((f_sig & 0x00003fffu) != 0x00001000u) || (f & 0x000007ffu)) f_sig += 0x00001000u;
        h_sig = (uint16_t)(f_sig >> 13);
        return (uint16_t)(h_sgn + h_sig);
    }
    h_exp = (uint16_t)((f_exp - 0x38000000u) >> 13);
    f_sig = f & 0x007fffffu;
    if ((f_sig & 0x00003fffu) != 0x00001000u) f_sig += 0x00001000u;
    h_sig = (uint16_t)(f_sig >> 13);
    h_sig = (uint16_t)(h_sig + h_exp);   // a carry into the exponent is right
    return (uint16_t)(h_sgn + h_sig);
}

// scipy.signal.butter(4, 900, fs=24000, output="sos") and sosfilt_zi of it, to the last bit
const double SOS[2][6] = {
    {0.0001441202240753834, 0.0002882404481507668, 0.0001441202240753834, 1.0, -1.5997196710501609, 0.6451760153130949},
    {1.0, 2.0, 1.0, 1.0, -1.7852530572537355, 0.835981368617006},
};
const double ZI[2][2] = {{0.012537957616742264, -0.008038052223153846}, {0.9873179221591845, -0.82329929077619}};

// scipy's _sosfilt (direct form II transposed), in place, from the initial state zi * x0
void sosfilt(std::vector<double> &x, double x0) {
    double z[2][2];
    for (int s = 0; s < 2; s++) { z[s][0] = ZI[s][0] * x0; z[s][1] = ZI[s][1] * x0; }
    for (double &v : x) {
        double cur = v;
        for (int s = 0; s < 2; s++) {
            double nw = SOS[s][0] * cur + z[s][0];
            z[s][0] = SOS[s][1] * cur - SOS[s][4] * nw + z[s][1];
            z[s][1] = SOS[s][2] * cur - SOS[s][5] * nw;
            cur = nw;
        }
        v = cur;
    }
}

// scipy.signal.sosfiltfilt with its default odd extension of 3 × (2 sections × 2 + 1) samples
std::vector<double> sosfiltfilt(const int16_t *x, int n) {
    const int edge = 15;
    std::vector<double> ext;
    ext.reserve((size_t)n + 2 * edge);
    const double first = x[0], last = x[n - 1];
    for (int i = edge; i >= 1; i--) ext.push_back(2 * first - (double)x[i]);
    for (int i = 0; i < n; i++) ext.push_back((double)x[i]);
    for (int i = n - 2; i >= n - 1 - edge; i--) ext.push_back(2 * last - (double)x[i]);
    sosfilt(ext, ext[0]);
    std::reverse(ext.begin(), ext.end());
    sosfilt(ext, ext[0]);
    std::reverse(ext.begin(), ext.end());
    return std::vector<double>(ext.begin() + edge, ext.end() - edge);
}

// np.percentile(v, 99.5) (linear): the two order statistics around the virtual index, interpolated as numpy's _lerp
double percentile995(std::vector<double> v) {
    const double n = (double)v.size(), q = 99.5 / 100;
    double virt = n * q + (1 + q * (1 - 1 - 1)) - 1;
    double prev = std::floor(virt);
    double gamma = virt - prev;
    size_t lo = (size_t)std::max(0.0, std::min(prev, n - 1)), hi = (size_t)std::max(0.0, std::min(prev + 1, n - 1));
    std::nth_element(v.begin(), v.begin() + lo, v.end());
    double a = v[lo];
    double b = *std::min_element(v.begin() + lo + (lo + 1 < v.size() ? 1 : 0), v.end());
    if (hi == lo) b = a;
    double diff = b - a;
    return gamma >= 0.5 ? b - diff * (1 - gamma) : a + diff * gamma;
}

}  // namespace

extern "C" {

void ctr_float_to_half(const float *in, size_t count, uint16_t *out) {
    for (size_t i = 0; i < count; i++) out[i] = half_bits(in[i]);
}

int ctr_pitch_marks(const int16_t *x, int n, const float *lf0, int frames, int64_t *out) {
    if (n <= 15 || frames <= 0) return 0;   // scipy refuses a signal no longer than its padding
    std::vector<double> y = sosfiltfilt(x, n);
    // polarity: the sign with the larger peaks
    std::vector<double> neg(y.size());
    for (size_t i = 0; i < y.size(); i++) neg[i] = -y[i];
    if (percentile995(neg) > percentile995(y)) y.swap(neg);
    // f0 in float32, and the period P = sr / f0 in float32, as numpy computes them
    std::vector<float> f0(frames);
    for (int i = 0; i < frames; i++) {
        float c = std::min(std::max(lf0[i], 3.0f), 7.0f);
        f0[i] = lf0[i] > -1e9f ? expf(c) : 0.0f;
    }
    const int fp = 120;
    int count = 0;
    int64_t lastPos = -1;
    bool lastVoiced = false;
    int64_t t = 0;
    while (t < n) {
        int fr = std::min((int)((double)t / fp), frames - 1);
        if (f0[fr] > 0) {
            float P = 24000.0f / f0[fr];
            int64_t lo, hi;
            if (count > 0 && lastVoiced) {
                float c = (float)lastPos + P;
                lo = (int64_t)(c - 0.25f * P);
                hi = (int64_t)(c + 0.25f * P) + 1;
            } else {
                lo = t;
                hi = (int64_t)((float)t + P) + 1;
            }
            lo = std::max<int64_t>(lo, 0);
            hi = std::min<int64_t>(hi, n);
            if (hi <= lo) break;
            int64_t m = lo + (int64_t)(std::max_element(y.begin() + lo, y.begin() + hi) - (y.begin() + lo));
            if (count > 0 && m <= lastPos) m = lastPos + 1;
            out[count++] = m * 2 + 1;
            lastPos = m; lastVoiced = true;
            t = m + 1;
        } else {
            int64_t m = count > 0 ? lastPos + fp : 0;
            if (m >= n) break;
            out[count++] = m * 2;
            lastPos = m; lastVoiced = false;
            t = m + 1;
        }
    }
    return count;
}

}  // extern "C"
