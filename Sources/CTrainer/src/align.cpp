// Monophone forced alignment: the original trainer's scripts/align.py (Riad Assoum, Fasih, GPL-3.0). A 5-state
// left-to-right HMM per phone, one diagonal Gaussian per state, over 31 mel-cepstra and their deltas; Viterbi
// training from a uniform split, then optional pauses between words. The sums follow numpy's order (each utterance
// accumulates on its own, utterances are added in order), so the models and alignments are the original's.
#define ACCELERATE_NEW_LAPACK
#include "CTrainer.h"
#pragma clang fp contract(off)   // numpy rounds every operation: no fused multiply-adds
#include "numpy_sum.hpp"

#include <Accelerate/Accelerate.h>
#include <cmath>
#include <cstring>
#include <map>
#include <vector>

namespace {

constexpr int NS = CTR_ALIGN_STATES, D = CTR_ALIGN_DIM;

struct PhoneAcc {
    double n[NS] = {};
    double s1[NS][D] = {};
    double s2[NS][D] = {};
};

// a dict of phone -> accumulators, in insertion order (Python's dict order matters for the global variance)
struct Accumulators {
    std::vector<int> order;
    std::map<int, PhoneAcc> acc;
    PhoneAcc &at(int p) {
        auto it = acc.find(p);
        if (it == acc.end()) { order.push_back(p); it = acc.emplace(p, PhoneAcc()).first; }
        return it->second;
    }
};

}  // namespace

struct ctr_align_utt {
    Accumulators a;
    std::vector<int32_t> segments;   // (phone, unit, state, start, end) per segment, units renumbered
    double score = 0;
};

struct ctr_align_totals {
    Accumulators a;
};

struct ctr_align_models {
    int phones = 0;
    std::vector<uint8_t> present;
    std::vector<float> mu, var;   // phones × NS × D
};

extern "C" {

void ctr_align_observations(const float *mgc, int frames, float *obs) {
    const int d = D / 2;
    for (int t = 0; t < frames; t++) {
        const float *x = mgc + (size_t)t * d;
        const float *a = mgc + (size_t)(t + 1 < frames ? t + 1 : t) * d;   // edge padding
        const float *b = mgc + (size_t)(t > 0 ? t - 1 : t) * d;
        float *o = obs + (size_t)t * D;
        for (int k = 0; k < d; k++) {
            o[k] = x[k];
            float diff = a[k] - b[k];
            o[d + k] = 0.5f * diff;
        }
    }
}

ctr_align_utt *ctr_align_init_utterance(const float *obs, int frames, const int32_t *phones, int count) {
    const int S = count * NS;
    if (frames < S || count == 0) return nullptr;
    auto *u = new ctr_align_utt();
    // np.linspace(0, T, S + 1).astype(int)
    const double step = (double)frames / S;
    std::vector<int> b(S + 1);
    for (int k = 0; k <= S; k++) b[k] = (int)(k * step);
    b[S] = frames;
    float colsum[D];
    for (int s = 0; s < S; s++) {
        const int p = phones[s / NS], j = s % NS;
        PhoneAcc &a = u->a.at(p);
        // seg.sum(0) in float32, row after row; (seg ** 2 as float64).sum(0) likewise in float64
        std::fill(colsum, colsum + D, 0.0f);
        double sq[D] = {};
        for (int t = b[s]; t < b[s + 1]; t++) {
            const float *x = obs + (size_t)t * D;
            for (int k = 0; k < D; k++) {
                colsum[k] += x[k];
                double v = x[k];
                sq[k] += v * v;
            }
        }
        a.n[j] += b[s + 1] - b[s];
        for (int k = 0; k < D; k++) { a.s1[j][k] += colsum[k]; a.s2[j][k] += sq[k]; }
    }
    return u;
}

ctr_align_utt *ctr_align_iterate_utterance(const ctr_align_models *m, const float *obs, int frames,
                                           const int32_t *phones, const uint8_t *word_end, int count, int32_t pau,
                                           int pauses, int keep) {
    // build_graph: an optional pause after each word-final phone, unless a pause is already there or it is the last
    struct Unit { int phone; bool optional; };
    std::vector<Unit> units;
    for (int k = 0; k < count; k++) {
        units.push_back({phones[k], false});
        if (pauses && word_end[k] && k + 1 < count && phones[k + 1] != pau && phones[k] != pau) units.push_back({pau, true});
    }
    const int S = (int)units.size() * NS, U = (int)units.size();
    if (S == 0 || frames < U) return nullptr;
    for (const Unit &u : units)
        if (u.phone < 0 || u.phone >= m->phones || !m->present[u.phone]) return nullptr;
    std::vector<int> prev2(S, -1);
    for (int ui = 0; ui + 1 < U; ui++)
        if (units[ui].optional) prev2[(ui + 1) * NS] = ui * NS - 1;   // skip edge over an optional pause

    // loglik: -0.5 Σ log var - 0.5 ((x²)·iv - (2x)·(mu iv) + Σ mu² iv), in float32 as numpy computes it
    std::vector<float> mu((size_t)S * D), iv((size_t)S * D), muiv((size_t)S * D), cst(S), quad(S);
    std::vector<float> tmp(D);
    for (int s = 0; s < S; s++) {
        const int p = units[s / NS].phone, j = s % NS;
        const float *pm = m->mu.data() + ((size_t)p * NS + j) * D, *pv = m->var.data() + ((size_t)p * NS + j) * D;
        for (int k = 0; k < D; k++) {
            mu[(size_t)s * D + k] = pm[k];
            iv[(size_t)s * D + k] = 1.0f / pv[k];
            tmp[k] = logf(pv[k]);
        }
        cst[s] = -0.5f * ctr::pairwise_sum(tmp.data(), D);
        for (int k = 0; k < D; k++) {
            float a = mu[(size_t)s * D + k];
            muiv[(size_t)s * D + k] = a * iv[(size_t)s * D + k];
            float sq = a * a;
            tmp[k] = sq * iv[(size_t)s * D + k];
        }
        quad[s] = ctr::pairwise_sum(tmp.data(), D);
    }
    std::vector<float> x2((size_t)frames * D), x2t((size_t)frames * D);
    for (size_t i = 0; i < (size_t)frames * D; i++) { x2[i] = obs[i] * obs[i]; x2t[i] = 2 * obs[i]; }
    std::vector<float> A((size_t)frames * S), B((size_t)frames * S);
    // numpy's matmul with a transposed right operand: cblas_sgemm(RowMajor, NoTrans, Trans, ...)
    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, frames, S, D, 1.0f, x2.data(), D, iv.data(), D, 0.0f, A.data(), S);
    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, frames, S, D, 1.0f, x2t.data(), D, muiv.data(), D, 0.0f, B.data(), S);
    x2.clear(); x2.shrink_to_fit(); x2t.clear(); x2t.shrink_to_fit();
    // ll[t, s] = cst[s] - 0.5 q[t, s], as float64 (A is reused for it)
    std::vector<double> ll((size_t)frames * S);
    for (int t = 0; t < frames; t++)
        for (int s = 0; s < S; s++) {
            size_t i = (size_t)t * S + s;
            float q = A[i] - B[i];
            q = q + quad[s];
            float h = 0.5f * q;
            ll[i] = (double)(cst[s] - h);
        }
    A.clear(); A.shrink_to_fit(); B.clear(); B.shrink_to_fit();

    // viterbi: from state 0 to state S-1; stay, then the previous state, then the skip edge, each only if strictly better
    const double NEG = -1e30;
    std::vector<double> dp(S, NEG), nw(S);
    std::vector<int32_t> bp((size_t)frames * S, 0);
    dp[0] = ll[0];
    for (int t = 1; t < frames; t++) {
        std::fill(nw.begin(), nw.end(), NEG);
        const double *lt = ll.data() + (size_t)t * S;
        int32_t *bt = bp.data() + (size_t)t * S;
        for (int s = 0; s < S; s++) {
            double best = dp[s];
            int arg = s;
            if (s > 0 && dp[s - 1] > best) { best = dp[s - 1]; arg = s - 1; }
            int p = prev2[s];
            if (p >= 0 && dp[p] > best) { best = dp[p]; arg = p; }
            if (best > NEG) { nw[s] = best + lt[s]; bt[s] = arg; }
        }
        dp.swap(nw);
    }
    if (dp[S - 1] <= NEG) return nullptr;
    const double score = dp[S - 1];
    if (score < -1e29) return nullptr;
    std::vector<int32_t> path(frames);
    for (int t = frames - 1, s = S - 1; t >= 0; t--) { path[t] = s; s = bp[(size_t)t * S + s]; }
    bp.clear(); bp.shrink_to_fit(); ll.clear(); ll.shrink_to_fit();

    auto *u = new ctr_align_utt();
    u->score = score / frames;
    for (int t = 0; t < frames; t++) {
        const int s = path[t], p = units[s / NS].phone, j = s % NS;
        PhoneAcc &a = u->a.at(p);
        const float *x = obs + (size_t)t * D;
        a.n[j] += 1;
        for (int k = 0; k < D; k++) {
            double v = x[k];
            a.s1[j][k] += v;
            a.s2[j][k] += v * v;
        }
    }
    if (keep) {
        // segments, with the units renumbered in order of appearance (skipped pauses leave no gap)
        std::map<int, int> renumber;
        int st = 0;
        for (int t = 1; t <= frames; t++) {
            if (t == frames || path[t] != path[st]) {
                const int s = path[st], ui = s / NS;
                auto it = renumber.find(ui);
                if (it == renumber.end()) it = renumber.emplace(ui, (int)renumber.size()).first;
                u->segments.insert(u->segments.end(), {units[ui].phone, it->second, s % NS, st, t});
                st = t;
            }
        }
    }
    return u;
}

int ctr_align_segments(const ctr_align_utt *u, int32_t *out) {
    const int n = (int)u->segments.size() / 5;
    if (out) std::memcpy(out, u->segments.data(), u->segments.size() * sizeof(int32_t));
    return n;
}

double ctr_align_score(const ctr_align_utt *u) { return u->score; }

void ctr_align_utt_free(ctr_align_utt *u) { delete u; }

ctr_align_totals *ctr_align_totals_new(void) { return new ctr_align_totals(); }

void ctr_align_totals_free(ctr_align_totals *t) { delete t; }

void ctr_align_merge(ctr_align_totals *t, const ctr_align_utt *u) {
    for (int p : u->a.order) {
        const PhoneAcc &src = u->a.acc.at(p);
        PhoneAcc &dst = t->a.at(p);
        for (int j = 0; j < NS; j++) {
            dst.n[j] += src.n[j];
            for (int k = 0; k < D; k++) { dst.s1[j][k] += src.s1[j][k]; dst.s2[j][k] += src.s2[j][k]; }
        }
    }
}

ctr_align_models *ctr_align_models_new(const ctr_align_totals *t, int phones) {
    // to_models: the global variance from every phone's sums (in dict order), a floor of 1% of it
    const auto &acc = t->a;
    double allc = 0;
    for (int p : acc.order) allc += ctr::pairwise_sum(acc.acc.at(p).n, NS);
    double g2[D] = {}, g1[D] = {};
    for (int p : acc.order) {
        const PhoneAcc &a = acc.acc.at(p);
        double c2[D] = {}, c1[D] = {};
        for (int j = 0; j < NS; j++)
            for (int k = 0; k < D; k++) { c2[k] += a.s2[j][k]; c1[k] += a.s1[j][k]; }
        for (int k = 0; k < D; k++) { g2[k] += c2[k]; g1[k] += c1[k]; }
    }
    double floor_[D];
    for (int k = 0; k < D; k++) {
        double m = g1[k] / allc;
        double gvar = g2[k] / allc - m * m;
        floor_[k] = 0.01 * gvar;
    }
    auto *m = new ctr_align_models();
    m->phones = phones;
    m->present.assign(phones, 0);
    m->mu.assign((size_t)phones * NS * D, 0);
    m->var.assign((size_t)phones * NS * D, 1);
    for (int p : acc.order) {
        if (p < 0 || p >= phones) continue;
        const PhoneAcc &a = acc.acc.at(p);
        m->present[p] = 1;
        for (int j = 0; j < NS; j++) {
            double c = std::fmax(a.n[j], 1.0);
            for (int k = 0; k < D; k++) {
                double mu = a.s1[j][k] / c;
                double v = std::fmax(a.s2[j][k] / c - mu * mu, floor_[k]);
                m->mu[((size_t)p * NS + j) * D + k] = (float)mu;
                m->var[((size_t)p * NS + j) * D + k] = (float)v;
            }
        }
    }
    return m;
}

void ctr_align_models_free(ctr_align_models *m) { delete m; }

}  // extern "C"
