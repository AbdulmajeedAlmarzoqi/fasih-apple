// The regression trees of a premium voice's models (the original trainer's unit/build_models.py fits them with
// scikit-learn 1.9.1): DecisionTreeRegressor(min_samples_leaf=L, max_leaf_nodes=M, random_state=0) with the squared
// error, the best splitter and best-first growth, for dense features without missing values or sample weights.
// Ported from scikit-learn's sklearn/tree/_tree.pyx, _splitter.pyx, _partitioner.pyx, _criterion.pyx and
// sklearn/utils/_sorting.pyx, _random.pxd (BSD-3-Clause: licenses/LICENSE-scikit-learn.txt), to its results bit for bit:
// the same random feature order, the same unstable sort (the order of the sums depends on it), the frontier as
// libc++'s heap orders it, and the fused multiply-adds where scikit-learn's arm64 build has them.
#include "CTrainer.h"
#pragma clang fp contract(off)   // fused multiply-adds only where written (std::fma)

#include <algorithm>
#include <cmath>
#include <cstring>
#include <utility>
#include <vector>

namespace {

typedef int64_t intp;

// utils/_random.pxd: our_rand_r and rand_int
inline uint32_t our_rand_r(uint32_t *seed) {
    if (*seed == 0) *seed = 1;
    *seed ^= (uint32_t)(*seed << 13);
    *seed ^= (uint32_t)(*seed >> 17);
    *seed ^= (uint32_t)(*seed << 5);
    return *seed % ((uint32_t)2147483647u + 1u);
}
inline intp rand_int(intp low, intp high, uint32_t *st) { return low + (intp)our_rand_r(st) % (high - low); }

// utils/_sorting.pyx: 3-way introsort of the feature values with their samples (not stable)
inline void sswap(float *v, intp *ix, intp i, intp j) {
    float tv = v[i]; v[i] = v[j]; v[j] = tv;
    intp ti = ix[i]; ix[i] = ix[j]; ix[j] = ti;
}
inline float median3(const float *v, intp n) {
    float a = v[0], b = v[n / 2], c = v[n - 1];
    if (a < b) {
        if (b < c) return b;
        else if (a < c) return c;
        else return a;
    } else if (b < c) {
        if (a < c) return a;
        else return c;
    }
    return b;
}
inline void sift_down(float *v, intp *s, intp start, intp end) {
    intp child, maxind, root = start;
    while (true) {
        child = root * 2 + 1;
        maxind = root;
        if (child < end && v[maxind] < v[child]) maxind = child;
        if (child + 1 < end && v[maxind] < v[child + 1]) maxind = child + 1;
        if (maxind == root) break;
        sswap(v, s, root, maxind);
        root = maxind;
    }
}
void heapsort_(float *v, intp *s, intp n) {
    intp start = (n - 2) / 2, end = n;
    while (true) {
        sift_down(v, s, start, end);
        if (start == 0) break;
        start -= 1;
    }
    end = n - 1;
    while (end > 0) {
        sswap(v, s, 0, end);
        sift_down(v, s, 0, end);
        end = end - 1;
    }
}
inline void insertion_sort(float *v, intp *ix, intp n) {
    for (intp i = 1; i < n; i++) {
        float tv = v[i]; intp ti = ix[i]; intp j = i;
        while (j > 0 && v[j - 1] > tv) { v[j] = v[j - 1]; ix[j] = ix[j - 1]; j--; }
        v[j] = tv; ix[j] = ti;
    }
}
void introsort_3way(float *v, intp *ix, intp n, intp maxd) {
    while (n > 15) {
        if (maxd <= 0) { heapsort_(v, ix, n); return; }
        maxd -= 1;
        float pivot = median3(v, n);
        intp i = 0, l = 0, r = n;
        while (i < r) {
            if (v[i] < pivot) { sswap(v, ix, i, l); i++; l++; }
            else if (v[i] > pivot) { r--; sswap(v, ix, i, r); }
            else { i++; }
        }
        introsort_3way(v, ix, l, maxd);
        v += r; ix += r; n -= r;
    }
    insertion_sort(v, ix, n);
}
void simultaneous_sort(float *v, intp *ix, intp n) {
    if (n == 0) return;
    intp maxd = 2 * (intp)std::log2((double)n);
    introsort_3way(v, ix, n, maxd);
}

// _criterion.pyx: MSE (RegressionCriterion), unit weights
struct MSE {
    const double *y = nullptr; intp K = 1; const intp *samples = nullptr;
    intp start = 0, pos = 0, end = 0;
    double wns = 0, wnns = 0, wnl = 0, wnr = 0, sq_sum_total = 0;
    std::vector<double> st, sl, sr;
    void setup(const double *y_, intp K_, const intp *s_, double wns_) {
        y = y_; K = K_; samples = s_; wns = wns_;
        st.assign(K, 0.0); sl.assign(K, 0.0); sr.assign(K, 0.0);
    }
    void init(intp s, intp e) {
        start = s; end = e; wnns = 0.0; sq_sum_total = 0.0;
        for (intp k = 0; k < K; k++) st[k] = 0.0;
        for (intp p = s; p < e; p++) {
            intp i = samples[p];
            for (intp k = 0; k < K; k++) {
                double yik = y[i * K + k];
                st[k] = st[k] + yik;
                sq_sum_total = std::fma(yik, yik, sq_sum_total);
            }
            wnns = wnns + 1.0;
        }
        reset();
    }
    void reset() {
        pos = start;
        for (intp k = 0; k < K; k++) { sl[k] = 0.0; sr[k] = st[k]; }
        wnl = 0.0; wnr = wnns;
    }
    void reverse_reset() {
        pos = end;
        for (intp k = 0; k < K; k++) { sr[k] = 0.0; sl[k] = st[k]; }
        wnr = 0.0; wnl = wnns;
    }
    void update(intp new_pos) {
        if ((new_pos - pos) <= (end - new_pos)) {
            for (intp p = pos; p < new_pos; p++) {
                intp i = samples[p];
                for (intp k = 0; k < K; k++) sl[k] = sl[k] + y[i * K + k];
                wnl = wnl + 1.0;
            }
        } else {
            reverse_reset();
            for (intp p = end - 1; p > new_pos - 1; p--) {
                intp i = samples[p];
                for (intp k = 0; k < K; k++) sl[k] = sl[k] - y[i * K + k];
                wnl = wnl - 1.0;
            }
        }
        wnr = wnns - wnl;
        for (intp k = 0; k < K; k++) sr[k] = st[k] - sl[k];
        pos = new_pos;
    }
    double node_impurity() const {
        double imp = sq_sum_total / wnns;
        for (intp k = 0; k < K; k++) { double t = st[k] / wnns; imp = imp - t * t; }
        return imp / (double)K;
    }
    // proxy_impurity_improvement: the compiled loop handles four outputs at a time without fusing, the rest fused
    double proxy() const {
        double pl = 0.0, pr = 0.0;
        intp k4 = (K >= 4) ? (K & ~(intp)3) : 0;
        for (intp k = 0; k < k4; k++) { pl = pl + sl[k] * sl[k]; pr = pr + sr[k] * sr[k]; }
        for (intp k = k4; k < K; k++) { pl = std::fma(sl[k], sl[k], pl); pr = std::fma(sr[k], sr[k], pr); }
        return pl / wnl + pr / wnr;
    }
    void children_impurity(double *il, double *ir) const {
        double sq_left = 0.0;
        for (intp p = start; p < pos; p++) {
            intp i = samples[p];
            for (intp k = 0; k < K; k++) { double yik = y[i * K + k]; sq_left = std::fma(yik, yik, sq_left); }
        }
        double sq_right = sq_sum_total - sq_left;
        double l = sq_left / wnl, r = sq_right / wnr;
        for (intp k = 0; k < K; k++) {
            double a = sl[k] / wnl; l = l - a * a;
            double b = sr[k] / wnr; r = r - b * b;
        }
        *il = l / (double)K; *ir = r / (double)K;
    }
    double impurity_improvement(double parent, double il, double ir) const {
        double a = wnns / wns;
        double t = std::fma(-wnr / wnns, ir, parent);
        t = std::fma(-wnl / wnns, il, t);
        return a * t;
    }
};

const float FEATURE_THRESHOLD = 1e-7f;
struct SplitRecord { intp feature, pos; double threshold, improvement, il, ir; };

// _splitter.pyx node_split_best with _partitioner.pyx DensePartitioner; the features are stored column by column
struct Splitter {
    const int16_t *X = nullptr; intp n = 0, nF = 0, L = 1, max_features = 0;
    std::vector<intp> samples, features;
    std::vector<float> fv;
    uint32_t rng = 0;
    MSE crit;
    intp start = 0, end = 0;

    inline float value(intp sample, intp feature) const { return (float)X[feature * n + sample]; }

    void node_split(double impurity, SplitRecord *out) {
        intp f_i = nF, f_j, p, p_prev;
        intp n_visited = 0, n_found = 0, n_drawn = 0, n_known = 0, n_total = 0;
        SplitRecord best;
        best.pos = end; best.feature = 0; best.threshold = 0.0;
        best.improvement = -INFINITY; best.il = INFINITY; best.ir = INFINITY;
        double best_proxy = -INFINITY;
        while (f_i > n_total && (n_visited < max_features || n_visited <= n_found + n_drawn)) {
            n_visited++;
            f_j = rand_int(n_drawn, f_i - n_found, &rng);
            if (f_j < n_known) { std::swap(features[n_drawn], features[f_j]); n_drawn++; continue; }
            f_j += n_found;
            intp feat = features[f_j];
            const int16_t *col = X + feat * n;
            for (intp i = start; i < end; i++) fv[i] = (float)col[samples[i]];
            simultaneous_sort(&fv[start], &samples[start], end - start);
            if (fv[end - 1] <= fv[start] + FEATURE_THRESHOLD) {
                std::swap(features[f_j], features[n_total]);
                n_found++; n_total++;
                continue;
            }
            f_i--;
            std::swap(features[f_i], features[f_j]);
            crit.reset();
            p = start;
            while (p < end) {
                p += 1;
                while (p < end && fv[p] <= fv[p - 1] + FEATURE_THRESHOLD) p += 1;
                p_prev = p - 1;
                if (p == end) continue;
                intp n_left = p - start, n_right = end - p;
                if (n_left < L || n_right < L) continue;
                crit.update(p);
                double proxy = crit.proxy();
                if (proxy > best_proxy) {
                    best_proxy = proxy;
                    best.feature = feat; best.pos = p;
                    best.threshold = (double)fv[p_prev] * 0.5 + (double)fv[p] * 0.5;
                }
            }
        }
        if (best.pos < end) {
            intp ps = start, pe = end;
            const int16_t *col = X + best.feature * n;
            while (ps < pe) {
                if ((double)(float)col[samples[ps]] <= best.threshold) ps++;
                else { pe--; std::swap(samples[ps], samples[pe]); }
            }
            crit.reset();
            crit.update(best.pos);
            crit.children_impurity(&best.il, &best.ir);
            best.improvement = crit.impurity_improvement(impurity, best.il, best.ir);
        }
        *out = best;
    }
};

// _tree.pyx BestFirstTreeBuilder: the frontier is a max-heap on improvement, as libc++'s push_heap / pop_heap keep it
struct FR { intp node_id, start, end, pos, depth; bool is_leaf; double impurity, il, ir, improvement; };
inline bool cmp(const FR &a, const FR &b) { return a.improvement < b.improvement; }
void sift_up(std::vector<FR> &h, intp len) {
    if (len > 1) {
        intp last = len - 1, l = (len - 2) / 2;
        if (cmp(h[l], h[last])) {
            FR t = h[last];
            do {
                h[last] = h[l]; last = l;
                if (l == 0) break;
                l = (l - 1) / 2;
            } while (cmp(h[l], t));
            h[last] = t;
        }
    }
}
void push_heap_(std::vector<FR> &h, const FR &r) { h.push_back(r); sift_up(h, (intp)h.size()); }
FR pop_heap_(std::vector<FR> &h) {
    intp len = (intp)h.size();
    if (len > 1) {
        FR top = h[0];
        intp hole = 0, child = 0;
        while (true) {   // libc++'s __floyd_sift_down
            child = 2 * child + 1;
            intp ci = child;
            if (child + 1 < len && cmp(h[ci], h[ci + 1])) { ci++; child++; }
            h[hole] = h[ci]; hole = ci;
            if (child > (len - 2) / 2) break;
        }
        intp last = len - 1;
        if (hole == last) h[hole] = top;
        else { h[hole] = h[last]; h[last] = top; sift_up(h, hole + 1); }
    }
    FR r = h.back();
    h.pop_back();
    return r;
}

struct Node { intp left, right, feature; double threshold, impurity; intp samples; };

}  // namespace

struct ctr_tree {
    intp outputs = 1;
    std::vector<Node> nodes;
    std::vector<double> value;   // nodes × outputs
};

extern "C" {

ctr_tree *ctr_tree_fit(const int16_t *Xcol, int64_t n, int64_t features, const double *y, int outputs,
                       int min_samples_leaf, int max_leaf_nodes, uint32_t seed) {
    if (n <= 0 || features <= 0 || outputs <= 0) return nullptr;
    const intp K = outputs, L = min_samples_leaf;
    const intp min_samples_split = std::max<intp>(2, 2 * L), max_depth = 2147483647;
    const double EPS = 2.220446049250313e-16;
    Splitter sp;
    sp.X = Xcol; sp.n = n; sp.nF = features; sp.L = L; sp.max_features = features;
    sp.rng = seed;
    sp.samples.resize(n);
    for (intp i = 0; i < n; i++) sp.samples[i] = i;
    double wns = 0.0;
    for (intp i = 0; i < n; i++) wns += 1.0;
    sp.features.resize(features);
    for (intp f = 0; f < features; f++) sp.features[f] = f;
    sp.fv.assign(n, 0.0f);
    sp.crit.setup(y, K, sp.samples.data(), wns);

    auto *t = new ctr_tree();
    t->outputs = K;
    auto add_split_node = [&](intp start, intp end, bool is_first, bool is_left, intp parent, intp depth,
                              double parent_impurity, FR *res) {
        sp.start = start; sp.end = end;
        sp.crit.init(start, end);
        double wnns = sp.crit.wnns;
        // a child's impurity is the one its parent's split computed
        double impurity = is_first ? sp.crit.node_impurity() : parent_impurity;
        intp nn = end - start;
        bool is_leaf = depth >= max_depth || nn < min_samples_split || nn < 2 * L || wnns < 2 * 0.0 || impurity <= EPS;
        SplitRecord split;
        std::memset(&split, 0, sizeof split);
        if (!is_leaf) {
            sp.node_split(impurity, &split);
            is_leaf = is_leaf || split.pos >= end || split.improvement + EPS < 0.0;
        }
        intp id = (intp)t->nodes.size();
        Node nd;
        nd.impurity = impurity; nd.samples = nn; nd.left = 0; nd.right = 0;
        if (parent != -2) { if (is_left) t->nodes[parent].left = id; else t->nodes[parent].right = id; }
        if (is_leaf) { nd.left = -1; nd.right = -1; nd.feature = -2; nd.threshold = -2.0; }
        else { nd.feature = split.feature; nd.threshold = split.threshold; }
        t->nodes.push_back(nd);
        for (intp k = 0; k < K; k++) t->value.push_back(sp.crit.st[k] / sp.crit.wnns);
        res->node_id = id; res->start = start; res->end = end; res->depth = depth; res->impurity = impurity;
        if (!is_leaf) {
            res->pos = split.pos; res->is_leaf = false; res->improvement = split.improvement;
            res->il = split.il; res->ir = split.ir;
        } else {
            res->pos = end; res->is_leaf = true; res->improvement = 0.0; res->il = impurity; res->ir = impurity;
        }
    };

    std::vector<FR> frontier;
    intp max_split_nodes = max_leaf_nodes - 1;
    FR left, right, rec;
    add_split_node(0, n, true, true, -2, 0, INFINITY, &left);
    push_heap_(frontier, left);
    while (!frontier.empty()) {
        rec = pop_heap_(frontier);
        bool is_leaf = rec.is_leaf || max_split_nodes <= 0;
        if (is_leaf) {
            Node &nd = t->nodes[rec.node_id];
            nd.left = -1; nd.right = -1; nd.feature = -2; nd.threshold = -2.0;
        } else {
            max_split_nodes -= 1;
            add_split_node(rec.start, rec.pos, false, true, rec.node_id, rec.depth + 1, rec.il, &left);
            add_split_node(rec.pos, rec.end, false, false, rec.node_id, rec.depth + 1, rec.ir, &right);
            push_heap_(frontier, left);
            push_heap_(frontier, right);
        }
    }
    return t;
}

int64_t ctr_tree_node_count(const ctr_tree *t) { return (int64_t)t->nodes.size(); }

int64_t ctr_tree_leaf_count(const ctr_tree *t) {
    int64_t n = 0;
    for (const Node &d : t->nodes) n += d.left == -1;
    return n;
}

void ctr_tree_export(const ctr_tree *t, int32_t *feature, double *threshold, int32_t *left, int32_t *right, double *value) {
    for (size_t i = 0; i < t->nodes.size(); i++) {
        const Node &d = t->nodes[i];
        feature[i] = (int32_t)d.feature; threshold[i] = d.threshold;
        left[i] = (int32_t)d.left; right[i] = (int32_t)d.right;
    }
    std::memcpy(value, t->value.data(), sizeof(double) * t->value.size());
}

void ctr_tree_node_stats(const ctr_tree *t, double *impurity, int64_t *samples) {
    for (size_t i = 0; i < t->nodes.size(); i++) { impurity[i] = t->nodes[i].impurity; samples[i] = t->nodes[i].samples; }
}

void ctr_tree_predict(const ctr_tree *t, const int16_t *Xcol, int64_t n, double *out) {
    const intp K = t->outputs;
    for (intp i = 0; i < n; i++) {
        intp id = 0;
        while (t->nodes[id].left != -1) {
            const Node &d = t->nodes[id];
            float xv = (float)Xcol[d.feature * n + i];
            id = ((double)xv <= d.threshold) ? d.left : d.right;
        }
        for (intp k = 0; k < K; k++) out[i * K + k] = t->value[id * K + k];
    }
}

void ctr_tree_free(ctr_tree *t) { delete t; }

}  // extern "C"
