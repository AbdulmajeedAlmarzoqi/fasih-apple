// CRawi: see include/rawi.h.
#include "rawi.h"

#define ACCELERATE_NEW_LAPACK 1
#include <Accelerate/Accelerate.h>
#include <fcntl.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

typedef struct {
    const float *W;   // [2][4H][NI]
    const float *R;   // [2][4H][H]
    const float *B;   // [2][8H]: input bias then recurrent bias
    uint32_t NI;
} rawi_layer;

struct rawi_model {
    void *map;
    size_t map_len;
    uint32_t V, E, H, C;
    const float *emb;     // [V][E]
    rawi_layer layer[2];
    const float *pw;      // [2H]
    const float *pb;      // [1]
    const float *vw;      // [2H][C]
    const float *vb;      // [C]
};

rawi_model *rawi_load(const char *path) {
    int fd = open(path, O_RDONLY);
    if (fd < 0) return NULL;
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size < 24) { close(fd); return NULL; }
    size_t len = (size_t)st.st_size;
    void *map = mmap(NULL, len, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (map == MAP_FAILED) return NULL;
    const uint8_t *p = map;
    uint32_t hdr[5];
    memcpy(hdr, p + 4, sizeof hdr);
    if (memcmp(p, "RAWI", 4) != 0 || hdr[0] != 1) { munmap(map, len); return NULL; }
    rawi_model *m = calloc(1, sizeof *m);
    if (!m) { munmap(map, len); return NULL; }
    m->map = map; m->map_len = len;
    m->V = hdr[1]; m->E = hdr[2]; m->H = hdr[3]; m->C = hdr[4];
    const size_t H = m->H, E = m->E;
    size_t need = 24 / sizeof(float) + (size_t)m->V * E;
    const float *f = (const float *)(p + 24);
    m->emb = f; f += (size_t)m->V * E;
    for (int l = 0; l < 2; l++) {
        size_t NI = l == 0 ? E : 2 * H;
        m->layer[l].NI = (uint32_t)NI;
        m->layer[l].W = f; f += 2 * 4 * H * NI;
        m->layer[l].R = f; f += 2 * 4 * H * H;
        m->layer[l].B = f; f += 2 * 8 * H;
        need += 2 * 4 * H * NI + 2 * 4 * H * H + 2 * 8 * H;
    }
    m->pw = f; f += 2 * H;
    m->pb = f; f += 1;
    m->vw = f; f += 2 * H * m->C;
    m->vb = f; f += m->C;
    need += 2 * H + 1 + 2 * H * m->C + m->C;
    if (need * sizeof(float) != len) { rawi_free(m); return NULL; }
    return m;
}

void rawi_free(rawi_model *m) {
    if (!m) return;
    if (m->map) munmap(m->map, m->map_len);
    free(m);
}

uint32_t rawi_vocab_size(const rawi_model *m) { return m->V; }
uint32_t rawi_class_count(const rawi_model *m) { return m->C; }

static inline void sigmoid(float *x, int n, float *tmp) {
    // 1 / (1 + exp(-x))
    float minus1 = -1.0f, one = 1.0f;
    vDSP_vsmul(x, 1, &minus1, tmp, 1, (vDSP_Length)n);
    vvexpf(tmp, tmp, &n);
    vDSP_vsadd(tmp, 1, &one, tmp, 1, (vDSP_Length)n);
    vvrecf(x, tmp, &n);
}

/// One bidirectional LSTM layer: X [T][NI] -> Y [T][2H] (forward half, then backward).
static void bilstm(const rawi_model *m, const rawi_layer *L, const float *X, size_t T, float *Y,
                   float *G, float *g, float *h, float *c, float *tmp) {
    const int H = (int)m->H, NI = (int)L->NI, H4 = 4 * H;
    for (int d = 0; d < 2; d++) {
        const float *W = L->W + (size_t)d * H4 * NI;
        const float *R = L->R + (size_t)d * H4 * H;
        const float *Bw = L->B + (size_t)d * 8 * H;
        const float *Br = Bw + H4;
        // G[t] = W x_t + Wb + Rb, for every t at once
        cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, (int)T, H4, NI, 1.0f, X, NI, W, NI, 0.0f, G, H4);
        for (size_t t = 0; t < T; t++) {
            vDSP_vadd(G + t * H4, 1, Bw, 1, G + t * H4, 1, (vDSP_Length)H4);
            vDSP_vadd(G + t * H4, 1, Br, 1, G + t * H4, 1, (vDSP_Length)H4);
        }
        memset(h, 0, sizeof(float) * H);
        memset(c, 0, sizeof(float) * H);
        for (size_t s = 0; s < T; s++) {
            size_t t = d == 0 ? s : T - 1 - s;
            memcpy(g, G + t * H4, sizeof(float) * H4);
            cblas_sgemv(CblasRowMajor, CblasNoTrans, H4, H, 1.0f, R, H, h, 1, 1.0f, g, 1);
            float *gi = g, *go = g + H, *gf = g + 2 * H, *gc = g + 3 * H;
            sigmoid(gi, H, tmp);
            sigmoid(go, H, tmp);
            sigmoid(gf, H, tmp);
            vvtanhf(gc, gc, &H);
            // c = f * c + i * c~
            vDSP_vmul(gf, 1, c, 1, c, 1, (vDSP_Length)H);
            vDSP_vma(gi, 1, gc, 1, c, 1, c, 1, (vDSP_Length)H);
            // h = o * tanh(c)
            vvtanhf(tmp, c, &H);
            vDSP_vmul(go, 1, tmp, 1, h, 1, (vDSP_Length)H);
            memcpy(Y + t * 2 * H + (size_t)d * H, h, sizeof(float) * H);
        }
    }
}

int rawi_run(const rawi_model *m, const int32_t *ids, size_t T, int32_t *classes) {
    return rawi_run_conf(m, ids, T, classes, NULL);
}

int rawi_run_conf(const rawi_model *m, const int32_t *ids, size_t T, int32_t *classes, float *conf) {
    if (T == 0) return 0;
    const size_t H = m->H, E = m->E, C = m->C;
    size_t floats = T * E + 2 * (T * 2 * H) + T * 4 * H + 4 * H + 3 * H + T * C + T;
    float *buf = malloc(floats * sizeof(float));
    if (!buf) return -1;
    float *X = buf, *Y1 = X + T * E, *Y2 = Y1 + T * 2 * H, *G = Y2 + T * 2 * H;
    float *g = G + T * 4 * H, *h = g + 4 * H, *c = h + H, *tmp = c + H;
    float *V = tmp + H, *P = V + T * C;
    for (size_t t = 0; t < T; t++) {
        int32_t id = ids[t];
        if (id < 0 || (uint32_t)id >= m->V) id = 1;   // <UNK>
        memcpy(X + t * E, m->emb + (size_t)id * E, sizeof(float) * E);
    }
    bilstm(m, &m->layer[0], X, T, Y1, G, g, h, c, tmp);
    bilstm(m, &m->layer[1], Y1, T, Y2, G, g, h, c, tmp);
    // heads
    cblas_sgemv(CblasRowMajor, CblasNoTrans, (int)T, (int)(2 * H), 1.0f, Y2, (int)(2 * H), m->pw, 1, 0.0f, P, 1);
    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, (int)T, (int)C, (int)(2 * H), 1.0f, Y2, (int)(2 * H),
                m->vw, (int)C, 0.0f, V, (int)C);
    for (size_t t = 0; t < T; t++) {
        const float p = P[t] + m->pb[0];
        if (p > 0.0f) {
            const float *row = V + t * C;
            size_t best = 0;
            float bv = row[0] + m->vb[0];
            for (size_t k = 1; k < C; k++) {
                float v = row[k] + m->vb[k];
                if (v > bv) { bv = v; best = k; }
            }
            classes[t] = (int32_t)best;
            if (conf) {
                // Fasih 2.1's rawi_native.c: min(sigmoid(presence), largest softmax probability of the value head)
                float sum = 0.0f;
                for (size_t k = 0; k < C; k++) sum += expf(row[k] + m->vb[k] - bv);
                const float pr = 1.0f / (1.0f + expf(-p)), sm = 1.0f / sum;
                conf[t] = pr < sm ? pr : sm;
            }
        } else {
            classes[t] = 0;
            if (conf) conf[t] = 1.0f - 1.0f / (1.0f + expf(-p));   // 1 - sigmoid(presence)
        }
    }
    free(buf);
    return 0;
}
