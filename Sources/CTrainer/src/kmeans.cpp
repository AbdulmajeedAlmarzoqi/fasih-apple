// k-means for the premium pack's product vector quantization (the original trainer's unit/vq_units.py uses
// scikit-learn's MiniBatchKMeans on random batches; this is the full-batch algorithm it approximates: k-means++
// seeding, then Lloyd's iterations to convergence, the best of a few seedings).
#include "CTrainer.h"

#include <dispatch/dispatch.h>
#include <algorithm>
#include <cfloat>
#include <cmath>
#include <cstring>
#include <vector>

namespace {

// splitmix64: a small deterministic generator for the seeding
struct Random {
    uint64_t s;
    uint64_t next() {
        uint64_t z = (s += 0x9E3779B97F4A7C15ull);
        z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ull;
        z = (z ^ (z >> 27)) * 0x94D049BB133111EBull;
        return z ^ (z >> 31);
    }
    double uniform() { return (next() >> 11) * (1.0 / 9007199254740992.0); }
};

inline double dist2(const float *a, const float *b, int dim) {
    double d = 0;
    for (int j = 0; j < dim; j++) { double t = (double)a[j] - (double)b[j]; d += t * t; }
    return d;
}

// the nearest center of every point, and the total squared distance: the points in chunks on every core, the
// chunks' distances added in order (the same result however the chunks are scheduled)
double assign(const float *X, int n, int dim, const std::vector<float> &C, int k, std::vector<int> &label) {
    const int chunk = 4096, chunks = (n + chunk - 1) / chunk;
    std::vector<double> part(chunks, 0.0);
    const float *cp = C.data();
    int *lp = label.data();
    double *pp = part.data();
    dispatch_apply((size_t)chunks, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t q) {
        double sum = 0;
        const int end = std::min(n, (int)(q + 1) * chunk);
        for (int i = (int)q * chunk; i < end; i++) {
            const float *x = X + (size_t)i * dim;
            double best = DBL_MAX;
            int arg = 0;
            for (int c = 0; c < k; c++) {
                double d = dist2(x, cp + (size_t)c * dim, dim);
                if (d < best) { best = d; arg = c; }
            }
            lp[i] = arg;
            sum += best;
        }
        pp[q] = sum;
    });
    double inertia = 0;
    for (double v : part) inertia += v;
    return inertia;
}

}  // namespace

extern "C" double ctr_kmeans(const float *X, int n, int dim, int k, int seedings, int max_iter, uint64_t seed, float *centers) {
    if (n <= 0 || k <= 0) return 0;
    Random rng{seed};
    double bestInertia = DBL_MAX;
    std::vector<float> C((size_t)k * dim);
    std::vector<int> label(n);
    std::vector<double> d2(n);
    for (int run = 0; run < std::max(1, seedings); run++) {
        // k-means++: the first center at random, each next one with probability proportional to its squared distance
        int first = (int)(rng.next() % (uint64_t)n);
        std::memcpy(C.data(), X + (size_t)first * dim, sizeof(float) * dim);
        for (int i = 0; i < n; i++) d2[i] = dist2(X + (size_t)i * dim, C.data(), dim);
        for (int c = 1; c < k; c++) {
            double total = 0;
            for (int i = 0; i < n; i++) total += d2[i];
            int pick = (int)(rng.next() % (uint64_t)n);
            if (total > 0) {
                double r = rng.uniform() * total, acc = 0;
                for (int i = 0; i < n; i++) { acc += d2[i]; if (acc >= r) { pick = i; break; } }
            }
            std::memcpy(C.data() + (size_t)c * dim, X + (size_t)pick * dim, sizeof(float) * dim);
            for (int i = 0; i < n; i++) d2[i] = std::min(d2[i], dist2(X + (size_t)i * dim, C.data() + (size_t)c * dim, dim));
        }
        // Lloyd's iterations until no point changes its center
        double inertia = assign(X, n, dim, C, k, label);
        std::vector<int> prev;
        for (int it = 0; it < max_iter; it++) {
            std::vector<double> sum((size_t)k * dim, 0.0);
            std::vector<int> count(k, 0);
            for (int i = 0; i < n; i++) {
                count[label[i]]++;
                for (int j = 0; j < dim; j++) sum[(size_t)label[i] * dim + j] += X[(size_t)i * dim + j];
            }
            for (int c = 0; c < k; c++) {
                if (count[c] == 0) {
                    // an empty center takes the point farthest from its own center
                    int far = 0; double fd = -1;
                    for (int i = 0; i < n; i++) {
                        double d = dist2(X + (size_t)i * dim, C.data() + (size_t)label[i] * dim, dim);
                        if (d > fd) { fd = d; far = i; }
                    }
                    std::memcpy(C.data() + (size_t)c * dim, X + (size_t)far * dim, sizeof(float) * dim);
                    label[far] = c;
                    continue;
                }
                for (int j = 0; j < dim; j++) C[(size_t)c * dim + j] = (float)(sum[(size_t)c * dim + j] / count[c]);
            }
            prev = label;
            inertia = assign(X, n, dim, C, k, label);
            if (prev == label) break;
        }
        if (inertia < bestInertia) {
            bestInertia = inertia;
            std::memcpy(centers, C.data(), sizeof(float) * C.size());
        }
    }
    return bestInertia;
}

extern "C" void ctr_nearest(const float *X, int n, int dim, const float *centers, int k, uint8_t *codes) {
    std::vector<float> C(centers, centers + (size_t)k * dim);
    std::vector<int> label(n);
    assign(X, n, dim, C, k, label);
    for (int i = 0; i < n; i++) codes[i] = (uint8_t)label[i];
}
