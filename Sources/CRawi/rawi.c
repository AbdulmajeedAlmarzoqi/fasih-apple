// CRawi: see include/rawi.h.
#include "rawi.h"

#define ACCELERATE_NEW_LAPACK 1
#include <Accelerate/Accelerate.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <math.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

enum { HIDDEN = 256, LAYERS = 2, TENSORS = 1 + 3 * 2 * LAYERS + 4 };

/// Where one tensor lies in the file (RAWN version 3: after its kind byte and its rows and columns), and its floats.
typedef struct {
    size_t offset;          // its data in the file
    uint8_t kind;           // 0 fp32, 1 fp16, 2 int8 per 32 weights, 3 int8 per row, 4 int4 per 32 weights
    uint32_t rows, cols;
    const float *f;         // the floats: in the file (version 1) or in the working copy
} tensor;

struct rawi_model {
    void *map;
    size_t map_len;
    uint32_t version, V, E, H, C;
    tensor emb;                                         // [V][E]
    tensor W[LAYERS][2], R[LAYERS][2], B[LAYERS][2];    // [4H][in], [4H][H], [4H]: gates i f g o, one bias
    tensor pw, pb, vw, vb;                              // [2H], [1], [C][2H], [C]
    // Versions 2 and 3: the weights as floats, worked out from the file, in purgeable memory that is volatile
    // (not counted against the process, and the system may take it back) while no run is in progress
    float *work;
    size_t work_bytes;
    pthread_mutex_t lock;
    int users;
};

static size_t tensor_count(const tensor *t) { return (size_t)t->rows * t->cols; }

/// The size of a tensor's data in a version 3 file.
static size_t tensor_bytes(uint8_t kind, uint32_t rows, size_t n) {
    switch (kind) {
    case 0: return n * 4;
    case 1: return n * 2;
    case 2: return n + n / 32 * 4;
    case 3: return n + (size_t)rows * 4;
    default: return n / 2 + n / 32 * 4;
    }
}

/// Reads where a tensor lies, checking its shape against the one expected (as rawi_native.c's rd_q does).
static int read_layout(const uint8_t *p, size_t len, size_t *o, uint32_t version, uint32_t rows, uint32_t cols, tensor *t) {
    const size_t n = (size_t)rows * cols;
    t->rows = rows; t->cols = cols;
    if (n == 0 || n > ((size_t)1 << 28)) return 0;
    if (version == 1 || version == 2) {
        t->kind = version == 1 ? 0 : 1;
        t->offset = *o;
        *o += n * (version == 1 ? 4 : 2);
        return *o <= len;
    }
    if (*o + 9 > len) return 0;
    uint32_t r, c;
    t->kind = p[*o];
    memcpy(&r, p + *o + 1, 4);
    memcpy(&c, p + *o + 5, 4);
    *o += 9;
    if (r != rows || c != cols || t->kind > 4) return 0;
    if ((t->kind == 2 || t->kind == 4) && n % 32) return 0;
    t->offset = *o;
    *o += tensor_bytes(t->kind, rows, n);
    return *o <= len;
}

/// IEEE half precision to float (exact).
static float half_to_float(uint16_t h) {
    const uint32_t sign = (uint32_t)(h & 0x8000) << 16, e = (h >> 10) & 31, f = h & 1023;
    float v;
    if (e == 0) v = ldexpf((float)f, -24);                      // zero and subnormals
    else if (e == 31) v = f ? NAN : INFINITY;
    else v = ldexpf((float)(f | 1024), (int)e - 25);
    uint32_t bits;
    memcpy(&bits, &v, 4);
    bits |= sign;
    memcpy(&v, &bits, 4);
    return v;
}

/// Writes a tensor's floats into `out`, as rawi_native.c's loader works them out: an int8 weight times its scale (one
/// float multiplication, so every processor gets the same floats).
static void expand(const uint8_t *p, const tensor *t, float *out) {
    const uint8_t *d = p + t->offset;
    const size_t n = tensor_count(t);
    switch (t->kind) {
    case 0:
        memcpy(out, d, n * 4);
        break;
    case 1:
        for (size_t i = 0; i < n; i++) { uint16_t h; memcpy(&h, d + 2 * i, 2); out[i] = half_to_float(h); }
        break;
    case 2: {
        const int8_t *q = (const int8_t *)d;
        for (size_t i = 0; i < n; i++) { float s; memcpy(&s, d + n + i / 32 * 4, 4); out[i] = (float)q[i] * s; }
        break;
    }
    case 3: {
        const int8_t *q = (const int8_t *)d;
        for (uint32_t r = 0; r < t->rows; r++) {
            float s;
            memcpy(&s, d + n + (size_t)r * 4, 4);
            float *row = out + (size_t)r * t->cols;
            vDSP_vflt8((const char *)(q + (size_t)r * t->cols), 1, row, 1, t->cols);   // exact: every int8 is a float
            vDSP_vsmul(row, 1, &s, row, 1, t->cols);
        }
        break;
    }
    case 4:
        for (size_t i = 0; i < n; i++) {
            const uint8_t v = d[i / 2];
            int nib = (i & 1) ? (int)(v >> 4) : (int)(v & 15);
            if (nib > 7) nib -= 16;
            float s;
            memcpy(&s, d + n / 2 + i / 32 * 4, 4);
            out[i] = (float)nib * s;
        }
        break;
    }
}

/// Every tensor, in the file's order.
static int all_tensors(rawi_model *m, tensor **out) {
    int k = 0;
    out[k++] = &m->emb;
    for (int l = 0; l < LAYERS; l++)
        for (int d = 0; d < 2; d++) { out[k++] = &m->W[l][d]; out[k++] = &m->R[l][d]; out[k++] = &m->B[l][d]; }
    out[k++] = &m->pw; out[k++] = &m->pb; out[k++] = &m->vw; out[k++] = &m->vb;
    return k;
}

/// Fills the working copy (versions 2 and 3).
static void fill(rawi_model *m) {
    tensor *ts[TENSORS];
    const int n = all_tensors(m, ts);
    for (int i = 0; i < n; i++) expand(m->map, ts[i], (float *)ts[i]->f);
}

static int set_volatile(rawi_model *m, int on) {
    int state = on ? VM_PURGABLE_VOLATILE : VM_PURGABLE_NONVOLATILE;
    if (vm_purgable_control(mach_task_self(), (vm_address_t)m->work, VM_PURGABLE_SET_STATE, &state) != KERN_SUCCESS)
        return -1;
    return state == VM_PURGABLE_EMPTY;   // the previous state: 1 when the system took the contents back
}

rawi_model *rawi_load(const char *path) {
    int fd = open(path, O_RDONLY);
    if (fd < 0) return NULL;
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size < 28) { close(fd); return NULL; }
    size_t len = (size_t)st.st_size;
    void *map = mmap(NULL, len, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (map == MAP_FAILED) return NULL;
    const uint8_t *p = map;
    uint32_t h[6];
    memcpy(h, p + 4, sizeof h);
    // RAWN, as Fasih's rawi_native.c checks it: version 1 (float32), 2 (float16) or 3 (a kind per tensor), hidden size
    // 256, two layers
    if (memcmp(p, "RAWN", 4) != 0 || h[0] < 1 || h[0] > 3 || h[3] != HIDDEN || h[4] != LAYERS
        || h[2] == 0 || h[2] % 8 || h[2] > 512 || h[1] == 0 || h[1] > 65536 || h[5] == 0 || h[5] > 1024) {
        munmap(map, len);
        return NULL;
    }
    rawi_model *m = calloc(1, sizeof *m);
    if (!m) { munmap(map, len); return NULL; }
    pthread_mutex_init(&m->lock, NULL);
    m->map = map; m->map_len = len;
    m->version = h[0]; m->V = h[1]; m->E = h[2]; m->H = h[3]; m->C = h[5];
    const uint32_t H = m->H, G = 4 * H;
    size_t o = 28;
    int ok = read_layout(p, len, &o, m->version, m->V, m->E, &m->emb);
    for (int l = 0; l < LAYERS && ok; l++)
        for (int d = 0; d < 2 && ok; d++) {
            const uint32_t in = l == 0 ? m->E : 2 * H;
            ok = read_layout(p, len, &o, m->version, G, in, &m->W[l][d]) && read_layout(p, len, &o, m->version, G, H, &m->R[l][d])
                && read_layout(p, len, &o, m->version, 1, G, &m->B[l][d]);
        }
    ok = ok && read_layout(p, len, &o, m->version, 1, 2 * H, &m->pw) && read_layout(p, len, &o, m->version, 1, 1, &m->pb)
        && read_layout(p, len, &o, m->version, m->C, 2 * H, &m->vw) && read_layout(p, len, &o, m->version, 1, m->C, &m->vb);
    if (!ok || o != len) { rawi_free(m); return NULL; }
    tensor *ts[TENSORS];
    const int nt = all_tensors(m, ts);
    if (m->version == 1) {
        // float32 throughout: the weights are the file's own pages (28-byte header, so every float is aligned)
        for (int i = 0; i < nt; i++) ts[i]->f = (const float *)(p + ts[i]->offset);
    } else {
        size_t floats = 0;
        for (int i = 0; i < nt; i++) floats += tensor_count(ts[i]);
        m->work_bytes = floats * sizeof(float);
        vm_address_t a = 0;
        if (vm_allocate(mach_task_self(), &a, m->work_bytes, VM_FLAGS_ANYWHERE | VM_FLAGS_PURGABLE) != KERN_SUCCESS) {
            rawi_free(m);
            return NULL;
        }
        m->work = (float *)a;
        float *f = m->work;
        for (int i = 0; i < nt; i++) { ts[i]->f = f; f += tensor_count(ts[i]); }
        fill(m);
    }
    // finite weights only, as rawi_native.c's loader requires
    for (int i = 0; i < nt; i++) {
        const float *f = ts[i]->f;
        const size_t n = tensor_count(ts[i]);
        for (size_t k = 0; k < n; k++)
            if (!isfinite(f[k])) { rawi_free(m); return NULL; }
    }
    if (m->work && set_volatile(m, 1) < 0) { rawi_free(m); return NULL; }
    return m;
}

void rawi_free(rawi_model *m) {
    if (!m) return;
    if (m->work) vm_deallocate(mach_task_self(), (vm_address_t)m->work, m->work_bytes);
    pthread_mutex_destroy(&m->lock);
    if (m->map) munmap(m->map, m->map_len);
    free(m);
}

uint32_t rawi_vocab_size(const rawi_model *m) { return m->V; }
uint32_t rawi_class_count(const rawi_model *m) { return m->C; }

/// A run begins: the working copy stays while it lasts, written again if the system took it back. 0, or -1.
static int begin(rawi_model *m) {
    if (!m->work) return 0;
    pthread_mutex_lock(&m->lock);
    int r = 0;
    if (m->users++ == 0) {
        const int was = set_volatile(m, 0);
        if (was < 0) { m->users--; r = -1; }
        else if (was == 1) fill(m);
    }
    pthread_mutex_unlock(&m->lock);
    return r;
}

static void end(rawi_model *m) {
    if (!m->work) return;
    pthread_mutex_lock(&m->lock);
    if (--m->users == 0) set_volatile(m, 1);
    pthread_mutex_unlock(&m->lock);
}

static inline void sigmoid(float *x, int n, float *tmp) {
    // 1 / (1 + exp(-x))
    float minus1 = -1.0f, one = 1.0f;
    vDSP_vsmul(x, 1, &minus1, tmp, 1, (vDSP_Length)n);
    vvexpf(tmp, tmp, &n);
    vDSP_vsadd(tmp, 1, &one, tmp, 1, (vDSP_Length)n);
    vvrecf(x, tmp, &n);
}

/// One bidirectional LSTM layer: X [T][in] -> Y [T][2H] (forward half, then backward).
static int bilstm(const rawi_model *m, int l, const float *X, size_t T, float *Y,
                   float *G, float *g, float *h, float *c, float *tmp, rawi_cancel_fn cancelled, void *context) {
    const int H = (int)m->H, in = (int)m->W[l][0].cols, H4 = 4 * H;
    for (int d = 0; d < 2; d++) {
        const float *W = m->W[l][d].f, *R = m->R[l][d].f, *B = m->B[l][d].f;
        if (cancelled && cancelled(context)) return 1;
        // G[t] = W x_t + b, for every t at once
        cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, (int)T, H4, in, 1.0f, X, in, W, in, 0.0f, G, H4);
        for (size_t t = 0; t < T; t++) vDSP_vadd(G + t * H4, 1, B, 1, G + t * H4, 1, (vDSP_Length)H4);
        memset(h, 0, sizeof(float) * H);
        memset(c, 0, sizeof(float) * H);
        for (size_t s = 0; s < T; s++) {
            // Keep the response to a VoiceOver stop independent of the length of the sentence.
            if (cancelled && (s & 15) == 0 && cancelled(context)) return 1;
            size_t t = d == 0 ? s : T - 1 - s;
            memcpy(g, G + t * H4, sizeof(float) * H4);
            cblas_sgemv(CblasRowMajor, CblasNoTrans, H4, H, 1.0f, R, H, h, 1, 1.0f, g, 1);
            // the gates in PyTorch's order: input, forget, cell, output
            float *gi = g, *gf = g + H, *gc = g + 2 * H, *go = g + 3 * H;
            sigmoid(gi, H, tmp);
            sigmoid(gf, H, tmp);
            sigmoid(go, H, tmp);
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
    return 0;
}

int rawi_run(rawi_model *m, const int32_t *ids, size_t T, int32_t *classes) {
    return rawi_run_conf(m, ids, T, classes, NULL);
}

int rawi_run_conf(rawi_model *m, const int32_t *ids, size_t T, int32_t *classes, float *conf) {
    return rawi_run_interruptible(m, ids, T, classes, conf, NULL, NULL);
}

int rawi_run_interruptible(rawi_model *m, const int32_t *ids, size_t T, int32_t *classes, float *conf,
                           rawi_cancel_fn cancelled, void *context) {
    if (T == 0) return 0;
    if (cancelled && cancelled(context)) return 1;
    const size_t H = m->H, E = m->E, C = m->C;
    size_t floats = T * E + 2 * (T * 2 * H) + T * 4 * H + 4 * H + 3 * H + T * C + T;
    float *buf = malloc(floats * sizeof(float));
    if (!buf) return -1;
    if (begin(m) != 0) { free(buf); return -1; }
    float *X = buf, *Y1 = X + T * E, *Y2 = Y1 + T * 2 * H, *G = Y2 + T * 2 * H;
    float *g = G + T * 4 * H, *h = g + 4 * H, *c = h + H, *tmp = c + H;
    float *V = tmp + H, *P = V + T * C;
    for (size_t t = 0; t < T; t++) {
        int32_t id = ids[t];
        if (id < 0 || (uint32_t)id >= m->V) id = 1;   // <UNK>
        memcpy(X + t * E, m->emb.f + (size_t)id * E, sizeof(float) * E);
    }
    if (bilstm(m, 0, X, T, Y1, G, g, h, c, tmp, cancelled, context) ||
        bilstm(m, 1, Y1, T, Y2, G, g, h, c, tmp, cancelled, context) ||
        (cancelled && cancelled(context))) {
        end(m);
        free(buf);
        return 1;
    }
    // heads: presence (is there a mark) and value (which mark), each row of the value head one class
    cblas_sgemv(CblasRowMajor, CblasNoTrans, (int)T, (int)(2 * H), 1.0f, Y2, (int)(2 * H), m->pw.f, 1, 0.0f, P, 1);
    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, (int)T, (int)C, (int)(2 * H), 1.0f, Y2, (int)(2 * H),
                m->vw.f, (int)(2 * H), 0.0f, V, (int)C);
    const float pb = m->pb.f[0];
    const float *vb = m->vb.f;
    for (size_t t = 0; t < T; t++) {
        const float p = P[t] + pb;
        if (p > 0.0f) {
            const float *row = V + t * C;
            size_t best = 0;
            float bv = row[0] + vb[0];
            for (size_t k = 1; k < C; k++) {
                float v = row[k] + vb[k];
                if (v > bv) { bv = v; best = k; }
            }
            classes[t] = (int32_t)best;
            if (conf) {
                // Fasih 2.1's rawi_native.c: min(sigmoid(presence), largest softmax probability of the value head)
                float sum = 0.0f;
                for (size_t k = 0; k < C; k++) sum += expf(row[k] + vb[k] - bv);
                const float pr = 1.0f / (1.0f + expf(-p)), sm = 1.0f / sum;
                conf[t] = pr < sm ? pr : sm;
            }
        } else {
            classes[t] = 0;
            if (conf) conf[t] = 1.0f - 1.0f / (1.0f + expf(-p));   // 1 - sigmoid(presence)
        }
    }
    end(m);
    free(buf);
    return 0;
}
