// Compact (HTS) voice training: the original trainer's scripts/train.py (Riad Assoum, Fasih, GPL-3.0): the
// statistics of every state of every phone, MDL decision-tree clustering, and the realignment with the tied models.
// numpy's order of operations is kept where the results depend on it.
#define ACCELERATE_NEW_LAPACK
#include "CTrainer.h"
#pragma clang fp contract(off)   // numpy rounds every operation
#include "numpy_sum.hpp"

#include <Accelerate/Accelerate.h>
#include <algorithm>
#include <cmath>
#include <cstring>
#include <map>
#include <memory>
#include <vector>

namespace {

const int NS = 5;

// with_deltas: [x, 0.5 (x[t+1] - x[t-1]), x[t+1] - 2 x[t] + x[t-1]], the edges repeated (float64)
std::vector<double> with_deltas(const std::vector<double> &x, int T, int D) {
    std::vector<double> out((size_t)T * 3 * D);
    for (int t = 0; t < T; t++) {
        const double *c = &x[(size_t)t * D];
        const double *p = &x[(size_t)(t > 0 ? t - 1 : 0) * D];
        const double *n = &x[(size_t)(t + 1 < T ? t + 1 : t) * D];
        double *o = &out[(size_t)t * 3 * D];
        for (int k = 0; k < D; k++) {
            o[k] = c[k];
            o[D + k] = 0.5 * (n[k] - p[k]);
            double a = n[k] - 2 * c[k];
            o[2 * D + k] = a + p[k];
        }
    }
    return out;
}

// scipy.ndimage.median_filter(v, size=25, mode="nearest") of a 1-D float64 signal
std::vector<double> median25(const std::vector<double> &v) {
    const int n = (int)v.size(), h = 12;
    std::vector<double> out(n), w(25);
    for (int i = 0; i < n; i++) {
        for (int k = -h; k <= h; k++) w[k + h] = v[std::min(std::max(i + k, 0), n - 1)];
        std::nth_element(w.begin(), w.begin() + h, w.end());
        out[i] = w[h];
    }
    return out;
}

}  // namespace

extern "C" int ctr_hts_stats_utterance(const float *mgc32, int mgcFrames, int dMgc, int noMgc, const float *bap32, int bapFrames,
                                       const float *lf032, int lf0Frames, const int32_t *segs, int nsegs, int nunits,
                                       const uint8_t *voiceless, int lf0Clean,
                                       float *dur, float *mgcRows, float *bapRows, float *lf0Rows) {
    const int DB = 7;
    std::vector<double> bap((size_t)bapFrames * DB);
    for (size_t i = 0; i < bap.size(); i++) bap[i] = bap32[i];
    const int mFrames = noMgc ? bapFrames : mgcFrames;
    std::vector<double> mgc((size_t)mFrames * dMgc, 0.0);
    if (!noMgc) for (size_t i = 0; i < mgc.size(); i++) mgc[i] = mgc32[i];
    const int T = std::min(mFrames, std::min(bapFrames, lf0Frames));
    // voiced only where Harvest and D4C agree (Harvest stretches voicing into fricatives)
    const int nl = std::min(lf0Frames, bapFrames);
    std::vector<double> lf0(nl);
    for (int t = 0; t < nl; t++) lf0[t] = bap[(size_t)t * DB] < -10.0 ? (double)lf032[t] : -1e10;
    if (lf0Clean) {
        // a voiced frame more than 5 semitones from the local median (125 ms) of the contour is set to that median
        std::vector<int> vi;
        for (int t = 0; t < nl; t++) if (lf0[t] > -1e9) vi.push_back(t);
        if (vi.size() >= 10) {
            std::vector<double> v(vi.size());
            for (size_t i = 0; i < vi.size(); i++) v[i] = lf0[vi[i]];
            std::vector<double> med = median25(v);
            const double limit = 5 * std::log(2.0) / 12;
            for (size_t i = 0; i < vi.size(); i++)
                if (std::fabs(v[i] - med[i]) > limit) lf0[vi[i]] = med[i];
        }
    }
    std::vector<double> M = with_deltas(mgc, T, dMgc), B = with_deltas(bap, T, DB);
    // lf0_windows: the static value where voiced, the deltas where three frames in a row are voiced
    std::vector<double> Fv((size_t)T * 3, 0.0);
    std::vector<uint8_t> Fok((size_t)T * 3, 0);
    for (int t = 0; t < T; t++) {
        bool v = lf0[t] > -1e9;
        Fv[(size_t)t * 3] = v ? lf0[t] : 0;
        Fok[(size_t)t * 3] = v;
    }
    if (T >= 3) {
        for (int t = 1; t < T - 1; t++) {
            bool both = lf0[t - 1] > -1e9 && lf0[t] > -1e9 && lf0[t + 1] > -1e9;
            Fv[(size_t)t * 3 + 1] = both ? 0.5 * (lf0[t + 1] - lf0[t - 1]) : 0;
            double a = lf0[t + 1] - 2 * lf0[t];
            Fv[(size_t)t * 3 + 2] = both ? a + lf0[t - 1] : 0;
            Fok[(size_t)t * 3 + 1] = both;
            Fok[(size_t)t * 3 + 2] = both;
        }
    }
    std::vector<int> S((size_t)nunits * NS * 2, 0);   // (start, end) of each state
    std::vector<uint8_t> seen((size_t)nunits * NS, 0);
    for (int i = 0; i < nsegs; i++) {
        int u = segs[4 * i], j = segs[4 * i + 1], s = segs[4 * i + 2], e = std::min(segs[4 * i + 3], T);
        if (u < 0 || u >= nunits || j < 0 || j >= NS) continue;
        dur[(size_t)u * NS + j] = (float)(double)(e - s);
        S[((size_t)u * NS + j) * 2] = s; S[((size_t)u * NS + j) * 2 + 1] = e;
        seen[(size_t)u * NS + j] = 1;
    }
    // voiceless consonants: states 1-3 unvoiced, whatever the pitch tracker said
    for (int u = 0; u < nunits; u++) {
        if (!voiceless[u]) continue;
        for (int j = 1; j <= 3; j++) {
            int s0 = S[((size_t)u * NS + j) * 2], e0 = S[((size_t)u * NS + j) * 2 + 1];
            for (int t = std::max(s0, 0); t < std::min(e0, T); t++) Fok[(size_t)t * 3] = Fok[(size_t)t * 3 + 1] = Fok[(size_t)t * 3 + 2] = 0;
        }
    }
    const int KM = 3 * dMgc, KB = 3 * DB;
    std::vector<double> s1, s2;
    for (int u = 0; u < nunits; u++) {
        for (int j = 0; j < NS; j++) {
            int s = S[((size_t)u * NS + j) * 2], e = S[((size_t)u * NS + j) * 2 + 1];
            int lo = std::max(s, 0), hi = std::max(lo, std::min(e, T));
            auto put = [&](const std::vector<double> &X, int K, float *row) {
                s1.assign(K, 0.0); s2.assign(K, 0.0);
                for (int t = lo; t < hi; t++) {
                    const double *x = &X[(size_t)t * K];
                    for (int k = 0; k < K; k++) { s1[k] += x[k]; double q = x[k] * x[k]; s2[k] += q; }
                }
                row[0] = (float)(double)(e - s);
                for (int k = 0; k < K; k++) { row[1 + k] = (float)s1[k]; row[1 + K + k] = (float)s2[k]; }
            };
            if (mgcRows) put(M, KM, mgcRows + ((size_t)u * NS + j) * (1 + 2 * KM));
            if (bapRows) put(B, KB, bapRows + ((size_t)u * NS + j) * (1 + 2 * KB));
            if (lf0Rows) {
                float *row = lf0Rows + ((size_t)u * NS + j) * 10;
                double cnt[3] = {0, 0, 0}, a[3] = {0, 0, 0}, b[3] = {0, 0, 0};
                for (int t = lo; t < hi; t++) {
                    for (int k = 0; k < 3; k++) {
                        double ok = Fok[(size_t)t * 3 + k] ? 1.0 : 0.0, v = Fv[(size_t)t * 3 + k];
                        cnt[k] += ok;
                        a[k] += v * ok;
                        double sq = v * v;
                        b[k] += sq * ok;
                    }
                }
                row[0] = (float)(double)(e - s);
                for (int k = 0; k < 3; k++) { row[1 + k] = (float)cnt[k]; row[4 + k] = (float)a[k]; row[7 + k] = (float)b[k]; }
            }
        }
    }
    (void)seen;
    return T;
}

// ---------------------------------------------------------------- MDL decision trees (train.py grow_tree)

namespace {

const double VFLOOR = 0.01;
const double LOG2PI = std::log(2 * 3.141592653589793);   // np.log(2 * np.pi)

struct Stream {
    int kind;        // 0: Gaussian (dur, mgc, bap: [n, s1(d), s2(d)]), 1: lf0 MSD ([T, nk(3), s1(3), s2(3)])
    int K, d, nparam;
    std::vector<double> gvar;

    // the log-likelihood of a node from its summed statistics (Stream.ll / gauss_ll)
    double ll(const double *s) const {
        if (kind == 1) {
            double T = s[0], g = 0;
            for (int k = 0; k < 3; k++) {
                double nk = s[1 + k], nkf = std::max(nk, 1e-8);
                double mu = s[4 + k] / nkf;
                double v = std::max(s[7 + k] / nkf - mu * mu, VFLOOR * gvar[k]);
                double t = (std::log(v) + 1) + LOG2PI;
                g += (-0.5 * nk) * t;
            }
            double nv = s[1], nu = std::max(T - nv, 0.0);
            double w = std::min(std::max(nv / std::max(T, 1e-8), 1e-6), 1 - 1e-6);
            return (g + nv * std::log(w)) + nu * std::log(1 - w);
        }
        double n = std::max(s[0], 1e-8);
        double logs[512];
        for (int k = 0; k < d; k++) {
            double mu = s[1 + k] / n;
            double v = std::max(s[1 + d + k] / n - mu * mu, VFLOOR * gvar[k]);
            logs[k] = std::log(v);
        }
        return (-0.5 * n) * (ctr::pairwise_sum(logs, d) + d * (1 + LOG2PI));
    }

    // Stream.pdf: the leaf's means and variances (and, for lf0, its voicing weight)
    void pdf(const double *s, float *out) const {
        if (kind == 1) {
            double T = s[0];
            for (int k = 0; k < 3; k++) {
                double nkf = std::max(s[1 + k], 1e-8), mu = s[4 + k] / nkf;
                out[k] = (float)mu;
                out[3 + k] = (float)std::max(s[7 + k] / nkf - mu * mu, VFLOOR * gvar[k]);
            }
            out[6] = (float)std::min(std::max(s[1] / std::max(T, 1e-8), 0.0), 1.0);
            return;
        }
        double n = std::max(s[0], 1e-8);
        for (int k = 0; k < d; k++) {
            double mu = s[1 + k] / n;
            out[k] = (float)mu;
            out[d + k] = (float)std::max(s[1 + d + k] / n - mu * mu, VFLOOR * gvar[k]);
        }
    }
};

struct Node {
    bool leaf = false;
    int q = -1, yes = -1, no = -1;
    std::vector<int64_t> items;
    std::vector<double> tot;
};

}  // namespace

struct ctr_mdl_tree {
    std::vector<Node> nodes;
    int pdfSize = 0;
    std::vector<float> pdfs;   // leaves × pdfSize, in node order
};

extern "C" {

ctr_mdl_tree *ctr_mdl_grow(const float *S32, const double *S64, int64_t n, int K, int lf0, const int32_t *codes, int fields,
                           int fieldCount, const int32_t *fieldColumn, const int32_t *fieldQuestions, const int32_t *fieldValues,
                           const double *membership, const int32_t *questionIds, double mdl, double minOcc, const double *pdfGvar) {
    auto row = [&](int64_t i, int k) -> double { return S64 ? S64[i * K + k] : (double)S32[i * K + k]; };
    Stream st;
    st.kind = lf0 ? 1 : 0;
    st.K = K;
    // Stream(): the totals over every row (row after row), the global variance and the parameter count
    std::vector<double> tot0(K, 0.0);
    for (int64_t i = 0; i < n; i++) for (int k = 0; k < K; k++) tot0[k] += row(i, k);
    if (lf0) {
        st.d = 3; st.nparam = 7;
        for (int k = 0; k < 3; k++) { double m = tot0[4 + k] / tot0[1 + k]; st.gvar.push_back(tot0[7 + k] / tot0[1 + k] - m * m); }
    } else {
        st.d = (K - 1) / 2; st.nparam = 2 * st.d;
        for (int k = 0; k < st.d; k++) { double m = tot0[1 + k] / tot0[0]; st.gvar.push_back(tot0[1 + st.d + k] / tot0[0] - m * m); }
    }
    // n_root: S[:, 0].sum(dtype=float64): numpy casts float32 in buffers of 8192 values and sums each pairwise; a
    // float64 column is summed pairwise whole
    double nroot = 0;
    {
        std::vector<double> col(n);
        for (int64_t i = 0; i < n; i++) col[i] = row(i, 0);
        if (S64) nroot = ctr::pairwise_sum(col.data(), n);
        else for (int64_t c0 = 0; c0 < n; c0 += 8192) nroot += ctr::pairwise_sum(col.data() + c0, std::min<int64_t>(8192, n - c0));
    }
    const double thresh = mdl * 0.5 * st.nparam * std::log(std::max(nroot, 2.0));

    // the fields' questions: offsets into the concatenated membership matrices
    std::vector<int64_t> qoff(fieldCount + 1, 0), moff(fieldCount + 1, 0);
    for (int f = 0; f < fieldCount; f++) {
        qoff[f + 1] = qoff[f] + fieldQuestions[f];
        moff[f + 1] = moff[f] + (int64_t)fieldQuestions[f] * fieldValues[f];
    }

    auto *t = new ctr_mdl_tree();
    t->pdfSize = lf0 ? 7 : 2 * st.d;
    std::vector<Node> &nodes = t->nodes;
    nodes.emplace_back();
    nodes[0].items.resize(n);
    for (int64_t i = 0; i < n; i++) nodes[0].items[i] = i;
    std::vector<int> queue = {0};
    std::vector<double> G, Y, gain, Nrow(K);
    while (!queue.empty()) {
        int ni = queue.back();
        queue.pop_back();
        const std::vector<int64_t> items = nodes[ni].items;
        std::vector<double> tot(K, 0.0);
        for (int64_t i : items) for (int k = 0; k < K; k++) tot[k] += row(i, k);
        const double base = st.ll(tot.data());
        double bestGain = thresh;
        int bestQ = -1, bestCol = -1;
        for (int f = 0; f < fieldCount; f++) {
            const int Q = fieldQuestions[f], V = fieldValues[f], col = fieldColumn[f];
            // G: the rows summed per value of the field, in item order (scipy's sparse product)
            G.assign((size_t)V * K, 0.0);
            for (int64_t i : items) {
                double *g = &G[(size_t)codes[i * fields + col] * K];
                for (int k = 0; k < K; k++) g[k] += row(i, k);
            }
            // Y = M @ G, as numpy's matmul calls BLAS
            Y.assign((size_t)Q * K, 0.0);
            cblas_dgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, Q, K, V, 1.0, membership + moff[f], V, G.data(), K, 0.0, Y.data(), K);
            gain.assign(Q, 0.0);
            for (int q = 0; q < Q; q++) {
                const double *y = &Y[(size_t)q * K];
                for (int k = 0; k < K; k++) Nrow[k] = tot[k] - y[k];
                double gq = (st.ll(y) + st.ll(Nrow.data())) - base;
                if (y[0] < minOcc || Nrow[0] < minOcc) gq = -INFINITY;
                gain[q] = gq;
            }
            // np.argmax: the first largest, or the first NaN
            int k = 0;
            for (int q = 0; q < Q; q++) {
                if (std::isnan(gain[q])) { k = q; break; }
                if (gain[q] > gain[k]) k = q;
            }
            if (gain[k] > bestGain) { bestGain = gain[k]; bestQ = questionIds[qoff[f] + k]; bestCol = col; }
        }
        if (bestQ < 0) {
            nodes[ni].leaf = true;
            nodes[ni].tot = tot;
            continue;
        }
        // the members answering yes (in item order), and the others
        int f = 0;
        while (fieldColumn[f] != bestCol) f++;
        int64_t qi = 0;
        while (questionIds[qoff[f] + qi] != bestQ) qi++;
        const double *mrow = membership + moff[f] + qi * fieldValues[f];
        Node yes, no;
        for (int64_t i : items) (mrow[codes[i * fields + bestCol]] != 0 ? yes : no).items.push_back(i);
        nodes[ni].q = bestQ;
        nodes[ni].yes = (int)nodes.size();
        nodes[ni].no = (int)nodes.size() + 1;
        nodes[ni].items.clear();
        nodes[ni].items.shrink_to_fit();
        nodes.push_back(std::move(yes));
        nodes.push_back(std::move(no));
        queue.push_back((int)nodes.size() - 2);
        queue.push_back((int)nodes.size() - 1);
    }
    // the leaves' pdfs: with the variance floor of the stream the caller names (the original's duration tree split at
    // pauses grows each side on zeroed rows but floors its pdfs with the whole statistics' variance)
    if (pdfGvar) for (int k = 0; k < (int)st.gvar.size(); k++) st.gvar[k] = pdfGvar[k];
    for (Node &nd : nodes) {
        if (!nd.leaf) continue;
        t->pdfs.resize(t->pdfs.size() + t->pdfSize);
        st.pdf(nd.tot.data(), &t->pdfs[t->pdfs.size() - t->pdfSize]);
    }
    return t;
}

int ctr_mdl_node_count(const ctr_mdl_tree *t) { return (int)t->nodes.size(); }
int ctr_mdl_pdf_size(const ctr_mdl_tree *t) { return t->pdfSize; }

// per node: question (-1 for a leaf), yes and no children; per leaf, in node order: pdf; per row: its leaf
void ctr_mdl_export(const ctr_mdl_tree *t, int32_t *question, int32_t *yes, int32_t *no, float *pdfs, int32_t *leafOf) {
    int leaf = 0;
    for (size_t i = 0; i < t->nodes.size(); i++) {
        const Node &nd = t->nodes[i];
        question[i] = nd.leaf ? -1 : nd.q;
        yes[i] = nd.yes; no[i] = nd.no;
        if (nd.leaf) {
            if (leafOf) for (int64_t r : nd.items) leafOf[r] = leaf;
            leaf++;
        }
    }
    if (pdfs) std::memcpy(pdfs, t->pdfs.data(), sizeof(float) * t->pdfs.size());
}

void ctr_mdl_free(ctr_mdl_tree *t) { delete t; }

}  // extern "C"

// ---------------------------------------------------------------- realignment (train.py realign)

// The utterance's frames re-segmented into its phones' 5 states with the tied 40-coefficient spectrum models (static,
// delta, delta-delta; float64), keeping the phone sequence: the state per frame in path. Returns the Viterbi score,
// or -1e30 when the utterance cannot be aligned.
extern "C" double ctr_hts_realign_utterance(const float *mgc32, int T, int D, const float *pdfs, int S, int32_t *path) {
    const int dd = 3 * D;
    if (T < S) return -1e30;
    std::vector<double> m((size_t)T * D);
    for (size_t i = 0; i < m.size(); i++) m[i] = mgc32[i];
    std::vector<double> x = with_deltas(m, T, D);
    std::vector<double> mu((size_t)S * dd), iv((size_t)S * dd), muiv((size_t)S * dd), quad(S), logs(S), tmp(dd);
    for (int s = 0; s < S; s++) {
        const float *p = pdfs + (size_t)s * 2 * dd;
        for (int k = 0; k < dd; k++) {
            double mk = p[k], vk = p[dd + k];
            mu[(size_t)s * dd + k] = mk;
            iv[(size_t)s * dd + k] = 1.0 / vk;
        }
        for (int k = 0; k < dd; k++) { double a = mu[(size_t)s * dd + k]; muiv[(size_t)s * dd + k] = a * iv[(size_t)s * dd + k]; tmp[k] = (a * a) * iv[(size_t)s * dd + k]; }
        quad[s] = ctr::pairwise_sum(tmp.data(), dd);
        for (int k = 0; k < dd; k++) tmp[k] = std::log((double)p[dd + k]);
        logs[s] = ctr::pairwise_sum(tmp.data(), dd);
    }
    std::vector<double> x2((size_t)T * dd), x2t((size_t)T * dd);
    for (size_t i = 0; i < x2.size(); i++) { x2[i] = x[i] * x[i]; x2t[i] = 2 * x[i]; }
    std::vector<double> A((size_t)T * S), B((size_t)T * S);
    cblas_dgemm(CblasRowMajor, CblasNoTrans, CblasTrans, T, S, dd, 1.0, x2.data(), dd, iv.data(), dd, 0.0, A.data(), S);
    cblas_dgemm(CblasRowMajor, CblasNoTrans, CblasTrans, T, S, dd, 1.0, x2t.data(), dd, muiv.data(), dd, 0.0, B.data(), S);
    std::vector<double> ll((size_t)T * S);
    for (int t = 0; t < T; t++)
        for (int s = 0; s < S; s++) {
            size_t i = (size_t)t * S + s;
            double q = (A[i] - B[i]) + quad[s];
            ll[i] = (-0.5 * q) - (0.5 * logs[s]);
        }
    // viterbi: from state 0 to the last; stay, else move on, only if strictly better
    const double NEG = -1e30;
    std::vector<double> dp(S, NEG), nw(S);
    std::vector<int32_t> bp((size_t)T * S, 0);
    dp[0] = ll[0];
    for (int t = 1; t < T; t++) {
        std::fill(nw.begin(), nw.end(), NEG);
        for (int s = 0; s < S; s++) {
            double best = dp[s];
            int arg = s;
            if (s > 0 && dp[s - 1] > best) { best = dp[s - 1]; arg = s - 1; }
            if (best > NEG) { nw[s] = best + ll[(size_t)t * S + s]; bp[(size_t)t * S + s] = arg; }
        }
        dp.swap(nw);
    }
    if (dp[S - 1] <= NEG) return NEG;
    for (int t = T - 1, s = S - 1; t >= 0; t--) { path[t] = s; s = bp[(size_t)t * S + s]; }
    return dp[S - 1];
}
