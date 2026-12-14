// CNeural: the operators (see nn.h for what is supported). Matrix products and convolutions go to Accelerate's BLAS
// and vDSP; the rest are plain loops the compiler vectorizes.
#include "nn.h"

#define ACCELERATE_NEW_LAPACK 1
#include <Accelerate/Accelerate.h>
#include <math.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>

#define NN_MAP_MIN (256 * 1024)

/// Scratch memory of a node (im2col, columns): mapped when large, for the same reason as large tensors.
static void *scratch(size_t bytes) {
    if (bytes < NN_MAP_MIN) return malloc(bytes ? bytes : 16);
    void *p = mmap(NULL, (bytes + 16383) & ~(size_t)16383, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    return p == MAP_FAILED ? NULL : p;
}

static void scratch_free(void *p, size_t bytes) {
    if (!p) return;
    if (bytes < NN_MAP_MIN) free(p);
    else munmap(p, (bytes + 16383) & ~(size_t)16383);
}

static int err(nn_model *m, const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(m->err, sizeof m->err, fmt, ap);
    va_end(ap);
    return -1;
}

// MARK: - tensors

#ifdef NN_PROFILE
int64_t nn_live_bytes, nn_peak_bytes;
#endif

void nn_release(nn_tensor *t) {
#ifdef NN_PROFILE
    if (t->buf && t->buf->refs == 1) nn_live_bytes -= t->count * (int64_t)nn_dtype_size(t->dtype);
#endif
    if (t->buf && --t->buf->refs == 0) {
        if (t->buf->mapped) munmap(t->buf->data, t->buf->mapped);
        else free(t->buf->data);
        free(t->buf);
    }
    t->buf = NULL;
    t->data = NULL;
    t->set = 0;
}

int nn_alloc(nn_tensor *t, int dtype, int rank, const int64_t *dims) {
    memset(t, 0, sizeof *t);
    t->dtype = dtype;
    t->rank = rank;
    t->count = 1;
    for (int i = 0; i < rank; i++) {
        t->dims[i] = dims[i];
        t->count *= dims[i];
    }
    size_t bytes = (size_t)t->count * nn_dtype_size(dtype);
    nn_buf *b = malloc(sizeof *b);
    void *d = NULL;
    size_t mapped = 0;
    if (b && bytes >= NN_MAP_MIN) {
        // large activations get pages of their own, given back the moment they are released: freed large blocks
        // that malloc keeps (its "large (empty)" regions) still count against the process, 50 MB of them after
        // one FastPitch sentence
        mapped = (bytes + 16383) & ~(size_t)16383;
        d = mmap(NULL, mapped, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
        if (d == MAP_FAILED) d = NULL;
    } else if (b && posix_memalign(&d, 64, bytes ? bytes : 64) != 0) {
        d = NULL;
    }
    if (!b || !d) {
        free(b);
        return -1;
    }
    b->refs = 1;
    b->data = d;
    b->mapped = mapped;
#ifdef NN_PROFILE
    nn_live_bytes += (int64_t)bytes;
    if (nn_live_bytes > nn_peak_bytes) nn_peak_bytes = nn_live_bytes;
#endif
    t->buf = b;
    t->data = d;
    t->set = 1;
    return 0;
}

void nn_view(nn_tensor *out, const nn_tensor *in, int rank, const int64_t *dims) {
    *out = *in;
    out->rank = rank;
    for (int i = 0; i < rank; i++) out->dims[i] = dims[i];
    if (out->buf) out->buf->refs++;
    out->set = 1;
}

/// The output written over input k, when that input is not needed after this node and has the output's type and shape.
static int take(nn_model *m, int k, nn_tensor *out, int dtype, int rank, const int64_t *dims) {
    if (!(m->donor >> k & 1)) return 0;
    nn_tensor *t = m->cur_in[k];
    if (!t || t->dtype != dtype || t->rank != rank) return 0;
    for (int i = 0; i < rank; i++)
        if (t->dims[i] != dims[i]) return 0;
    *out = *t;
    out->set = 1;
    t->buf = NULL;    // the output's now; the input still reads it during this node
    m->donor = 0;
    return 1;
}

#define ALLOC(t, dt, r, d) do { if (nn_alloc((t), (dt), (r), (d)) != 0) return err(m, "out of memory"); } while (0)

static int64_t norm_axis(int64_t a, int rank) { return a < 0 ? a + rank : a; }

/// An int64 (or int32) tensor's values as int64.
static int ints_of(nn_model *m, const nn_tensor *t, int64_t *out, int max, int *n) {
    if (!t) return err(m, "missing input");
    if (t->count > max) return err(m, "too many values (%lld)", (long long)t->count);
    for (int64_t i = 0; i < t->count; i++) {
        if (t->dtype == NN_I64) out[i] = ((const int64_t *)t->data)[i];
        else if (t->dtype == NN_I32) out[i] = ((const int32_t *)t->data)[i];
        else return err(m, "expected integers, got type %d", t->dtype);
    }
    *n = (int)t->count;
    return 0;
}

static int64_t scalar_i64(const nn_tensor *t) {
    switch (t->dtype) {
    case NN_I64: return ((const int64_t *)t->data)[0];
    case NN_I32: return ((const int32_t *)t->data)[0];
    case NN_F32: return (int64_t)((const float *)t->data)[0];
    case NN_F64: return (int64_t)((const double *)t->data)[0];
    default: return ((const uint8_t *)t->data)[0];
    }
}

static double scalar_f64(const nn_tensor *t) {
    switch (t->dtype) {
    case NN_F32: return ((const float *)t->data)[0];
    case NN_F64: return ((const double *)t->data)[0];
    case NN_I64: return (double)((const int64_t *)t->data)[0];
    case NN_I32: return ((const int32_t *)t->data)[0];
    default: return ((const uint8_t *)t->data)[0];
    }
}

// MARK: - broadcasting

/// Up to three operands walked over an output shape: dimensions merged where all operands continue contiguously (or
/// all repeat), so the innermost run is long and each operand's step in it is 0 or 1.
typedef struct {
    int nd, nops;
    int64_t d[NN_MAXRANK];
    int64_t s[3][NN_MAXRANK];
} bcast_t;

static int bshape(nn_model *m, int nops, const nn_tensor **x, int *rank, int64_t *dims) {
    int r = 0;
    for (int k = 0; k < nops; k++) if (x[k]->rank > r) r = x[k]->rank;
    for (int i = 0; i < r; i++) {
        int64_t d = 1;
        for (int k = 0; k < nops; k++) {
            int j = i - (r - x[k]->rank);
            int64_t e = j < 0 ? 1 : x[k]->dims[j];
            if (e == d || e == 1) continue;
            if (d == 1) d = e;
            else return err(m, "shapes do not broadcast");
        }
        dims[i] = d;
    }
    *rank = r;
    return 0;
}

static void bplan(bcast_t *b, int rank, const int64_t *dims, int nops, const nn_tensor **x) {
    int64_t d[NN_MAXRANK], s[3][NN_MAXRANK];
    for (int k = 0; k < nops; k++) {
        int64_t st = 1;
        for (int i = rank - 1; i >= 0; i--) {
            int j = i - (rank - x[k]->rank);
            int64_t e = j < 0 ? 1 : x[k]->dims[j];
            s[k][i] = (e == 1 && dims[i] != 1) ? 0 : st;
            if (e == 1) s[k][i] = 0;
            st *= e;
        }
    }
    int nd = 0;
    for (int i = 0; i < rank; i++) {
        if (dims[i] == 1) continue;
        if (nd > 0) {
            int merge = 1;
            for (int k = 0; k < nops; k++)
                if (s[k][nd - 1] != s[k][i] * dims[i]) merge = 0;
            if (merge) {
                d[nd - 1] *= dims[i];
                for (int k = 0; k < nops; k++) s[k][nd - 1] = s[k][i];
                continue;
            }
        }
        d[nd] = dims[i];
        for (int k = 0; k < nops; k++) s[k][nd] = s[k][i];
        nd++;
    }
    if (nd == 0) {
        d[0] = 1;
        for (int k = 0; k < nops; k++) s[k][0] = 0;
        nd = 1;
    }
    b->nd = nd;
    b->nops = nops;
    for (int i = 0; i < nd; i++) {
        b->d[i] = d[i];
        for (int k = 0; k < nops; k++) b->s[k][i] = s[k][i];
    }
}

/// Calls f(ctx, out offset, operand offsets, inner steps, n) for each innermost run.
typedef void (*brun_fn)(void *ctx, int64_t o, const int64_t *off, const int64_t *step, int64_t n);
static void bwalk(const bcast_t *b, void *ctx, brun_fn f) {
    int nd = b->nd;
    int64_t inner = b->d[nd - 1], total = 1;
    for (int i = 0; i < nd; i++) total *= b->d[i];
    int64_t step[3], off[3] = {0, 0, 0}, idx[NN_MAXRANK] = {0};
    for (int k = 0; k < b->nops; k++) step[k] = b->s[k][nd - 1];
    for (int64_t o = 0; o < total; o += inner) {
        f(ctx, o, off, step, inner);
        for (int i = nd - 2; i >= 0; i--) {
            idx[i]++;
            for (int k = 0; k < b->nops; k++) off[k] += b->s[k][i];
            if (idx[i] < b->d[i]) break;
            for (int k = 0; k < b->nops; k++) off[k] -= b->s[k][i] * b->d[i];
            idx[i] = 0;
        }
    }
}

typedef struct {
    int op, dtype;
    void *o;
    const void *a, *b, *c;
    size_t es;
} bin_ctx;

#define LOOP2(T, OT, EXPR)                                                                    \
    do {                                                                                      \
        OT *o = (OT *)x->o + oo;                                                              \
        const T *a = (const T *)x->a + off[0], *b = (const T *)x->b + off[1];                 \
        if (step[0] && step[1]) for (int64_t i = 0; i < n; i++) { T A = a[i], B = b[i]; o[i] = (OT)(EXPR); } \
        else if (step[0]) { T B = b[0]; for (int64_t i = 0; i < n; i++) { T A = a[i]; o[i] = (OT)(EXPR); } } \
        else if (step[1]) { T A = a[0]; for (int64_t i = 0; i < n; i++) { T B = b[i]; o[i] = (OT)(EXPR); } } \
        else { T A = a[0], B = b[0]; OT r = (OT)(EXPR); for (int64_t i = 0; i < n; i++) o[i] = r; } \
    } while (0)

#define CASES(T)                                                         \
    switch (x->op) {                                                     \
    case OP_ADD: LOOP2(T, T, A + B); break;                              \
    case OP_SUB: LOOP2(T, T, A - B); break;                              \
    case OP_MUL: LOOP2(T, T, A * B); break;                              \
    case OP_EQUAL: LOOP2(T, uint8_t, A == B); break;                     \
    case OP_LESS: LOOP2(T, uint8_t, A < B); break;                       \
    case OP_GREATER: LOOP2(T, uint8_t, A > B); break;                    \
    case OP_LESSEQ: LOOP2(T, uint8_t, A <= B); break;                    \
    case OP_GREATEREQ: LOOP2(T, uint8_t, A >= B); break;                 \
    }

static inline int64_t idiv(int64_t a, int64_t b) { return b ? a / b : 0; }
static inline int32_t idiv32(int32_t a, int32_t b) { return b ? a / b : 0; }

static void bin_run(void *ctx, int64_t oo, const int64_t *off, const int64_t *step, int64_t n) {
    bin_ctx *x = ctx;
    switch (x->dtype) {
    case NN_F32:
        CASES(float)
        if (x->op == OP_DIV) LOOP2(float, float, A / B);
        else if (x->op == OP_POW) LOOP2(float, float, B == 2.0f ? A * A : (B == 0.5f ? sqrtf(A) : powf(A, B)));
        break;
    case NN_I64:
        CASES(int64_t)
        if (x->op == OP_DIV) LOOP2(int64_t, int64_t, idiv(A, B));
        else if (x->op == OP_POW) LOOP2(int64_t, int64_t, (int64_t)pow((double)A, (double)B));
        break;
    case NN_I32:
        CASES(int32_t)
        if (x->op == OP_DIV) LOOP2(int32_t, int32_t, idiv32(A, B));
        else if (x->op == OP_POW) LOOP2(int32_t, int32_t, (int32_t)pow((double)A, (double)B));
        break;
    case NN_F64:
        CASES(double)
        if (x->op == OP_DIV) LOOP2(double, double, A / B);
        else if (x->op == OP_POW) LOOP2(double, double, pow(A, B));
        break;
    case NN_BOOL:
        if (x->op == OP_AND) LOOP2(uint8_t, uint8_t, A && B);
        else if (x->op == OP_OR) LOOP2(uint8_t, uint8_t, A || B);
        else if (x->op == OP_EQUAL) LOOP2(uint8_t, uint8_t, A == B);
        break;
    }
}

static int binary(nn_model *m, int op, const nn_tensor *a, const nn_tensor *b, nn_tensor *out) {
    if (a->dtype != b->dtype) return err(m, "operand types %d and %d differ", a->dtype, b->dtype);
    int dt = a->dtype;
    int cmp = op == OP_EQUAL || op == OP_LESS || op == OP_GREATER || op == OP_LESSEQ || op == OP_GREATEREQ;
    if ((op == OP_AND || op == OP_OR) && dt != NN_BOOL) return err(m, "And/Or on type %d", dt);
    if (dt == NN_BOOL && !(op == OP_AND || op == OP_OR || op == OP_EQUAL)) return err(m, "arithmetic on booleans");
    if (dt != NN_F32 && dt != NN_I64 && dt != NN_I32 && dt != NN_F64 && dt != NN_BOOL) return err(m, "type %d", dt);
    const nn_tensor *x[2] = {a, b};
    int rank;
    int64_t dims[NN_MAXRANK];
    if (bshape(m, 2, x, &rank, dims)) return -1;
    int odt = cmp || op == OP_AND || op == OP_OR ? NN_BOOL : dt;
    if (!take(m, 0, out, odt, rank, dims) && !take(m, 1, out, odt, rank, dims)) ALLOC(out, odt, rank, dims);
    if (out->count == 0) return 0;
    bcast_t bc;
    bplan(&bc, rank, dims, 2, x);
    bin_ctx c = {op, dt, out->data, a->data, b->data, NULL, 0};
    bwalk(&bc, &c, bin_run);
    return 0;
}

// MARK: - elementwise, one input

/// erf for n values, in blocks so exp is vectorized: Abramowitz and Stegun 7.1.26, absolute error under 1.5e-7 (float
/// rounding is about as large). Erf is how these models' GELU is exported, so it runs on every activation: libm's erff
/// took close to half of a vocoder's time.
static void erf_block(const float *x, float *y, int64_t n) {
    enum { B = 1024 };
    float e[B];
    for (int64_t at = 0; at < n; at += B) {
        int k = (int)(n - at < B ? n - at : B);
        const float *a = x + at;
        float *o = y + at;
        for (int i = 0; i < k; i++) e[i] = -a[i] * a[i];
        vvexpf(e, e, &k);
        for (int i = 0; i < k; i++) {
            float v = a[i], ax = fabsf(v);
            float t = 1.0f / (1.0f + 0.3275911f * ax);
            float poly = t * (0.254829592f + t * (-0.284496736f + t * (1.421413741f + t * (-1.453152027f + t * 1.061405429f))));
            float r = 1.0f - poly * e[i];
            o[i] = v < 0 ? -r : r;
        }
    }
}

static int unary(nn_model *m, int op, const nn_tensor *a, nn_tensor *out) {
    if (op == OP_NOT) {
        if (a->dtype != NN_BOOL) return err(m, "Not on type %d", a->dtype);
        ALLOC(out, NN_BOOL, a->rank, a->dims);
        const uint8_t *x = a->data;
        uint8_t *y = out->data;
        for (int64_t i = 0; i < a->count; i++) y[i] = !x[i];
        return 0;
    }
    if (op == OP_NEG && a->dtype == NN_I64) {
        ALLOC(out, NN_I64, a->rank, a->dims);
        for (int64_t i = 0; i < a->count; i++) ((int64_t *)out->data)[i] = -((const int64_t *)a->data)[i];
        return 0;
    }
    if (op == OP_ABS && a->dtype == NN_I64) {
        ALLOC(out, NN_I64, a->rank, a->dims);
        for (int64_t i = 0; i < a->count; i++) {
            int64_t v = ((const int64_t *)a->data)[i];
            ((int64_t *)out->data)[i] = v < 0 ? -v : v;
        }
        return 0;
    }
    if (a->dtype != NN_F32) return err(m, "%s on type %d", nn_op_name(op), a->dtype);
    if (!take(m, 0, out, NN_F32, a->rank, a->dims)) ALLOC(out, NN_F32, a->rank, a->dims);
    const float *x = a->data;
    float *y = out->data;
    int64_t n = a->count;
    int ni = (int)n;
    switch (op) {
    case OP_ERF: erf_block(x, y, n); break;
    case OP_EXP: if (n == ni) vvexpf(y, x, &ni); else for (int64_t i = 0; i < n; i++) y[i] = expf(x[i]); break;
    case OP_SQRT: for (int64_t i = 0; i < n; i++) y[i] = sqrtf(x[i]); break;
    case OP_RELU: for (int64_t i = 0; i < n; i++) y[i] = x[i] > 0 ? x[i] : 0; break;
    case OP_FLOOR: for (int64_t i = 0; i < n; i++) y[i] = floorf(x[i]); break;
    case OP_SIN: if (n == ni) vvsinf(y, x, &ni); else for (int64_t i = 0; i < n; i++) y[i] = sinf(x[i]); break;
    case OP_COS: if (n == ni) vvcosf(y, x, &ni); else for (int64_t i = 0; i < n; i++) y[i] = cosf(x[i]); break;
    case OP_NEG: for (int64_t i = 0; i < n; i++) y[i] = -x[i]; break;
    case OP_TANH: for (int64_t i = 0; i < n; i++) y[i] = tanhf(x[i]); break;
    case OP_SIGMOID: for (int64_t i = 0; i < n; i++) y[i] = 1.0f / (1.0f + expf(-x[i])); break;
    case OP_ABS: for (int64_t i = 0; i < n; i++) y[i] = fabsf(x[i]); break;
    default: return err(m, "unary %d", op);
    }
    return 0;
}

static int64_t f2i(double v) {
    if (v != v) return 0;
    if (v >= 9.2e18) return INT64_MAX;
    if (v <= -9.2e18) return INT64_MIN;
    return (int64_t)v;
}

static int cast(nn_model *m, const nn_tensor *a, int to, nn_tensor *out) {
    if (!nn_dtype_size(to) || to == NN_U8 || to == NN_I8) return err(m, "Cast to type %d", to);
    if (to == a->dtype) {
        nn_view(out, a, a->rank, a->dims);
        return 0;
    }
    ALLOC(out, to, a->rank, a->dims);
    for (int64_t i = 0; i < a->count; i++) {
        double d = 0;
        int64_t v = 0;
        int isf = 0;
        switch (a->dtype) {
        case NN_F32: d = ((const float *)a->data)[i]; isf = 1; break;
        case NN_F64: d = ((const double *)a->data)[i]; isf = 1; break;
        case NN_I64: v = ((const int64_t *)a->data)[i]; break;
        case NN_I32: v = ((const int32_t *)a->data)[i]; break;
        case NN_BOOL: case NN_U8: v = ((const uint8_t *)a->data)[i]; break;
        case NN_I8: v = ((const int8_t *)a->data)[i]; break;
        default: return err(m, "Cast from type %d", a->dtype);
        }
        switch (to) {
        case NN_F32: ((float *)out->data)[i] = isf ? (float)d : (float)v; break;
        case NN_F64: ((double *)out->data)[i] = isf ? d : (double)v; break;
        case NN_I64: ((int64_t *)out->data)[i] = isf ? f2i(d) : v; break;
        case NN_I32: ((int32_t *)out->data)[i] = (int32_t)(isf ? f2i(d) : v); break;
        case NN_BOOL: ((uint8_t *)out->data)[i] = isf ? d != 0 : v != 0; break;
        }
    }
    return 0;
}

static int clip(nn_model *m, nn_tensor **in, int nin, nn_tensor *out) {
    const nn_tensor *a = in[0];
    const nn_tensor *lo = nin > 1 ? in[1] : NULL, *hi = nin > 2 ? in[2] : NULL;
    if (!take(m, 0, out, a->dtype, a->rank, a->dims)) ALLOC(out, a->dtype, a->rank, a->dims);
    if (a->dtype == NN_F32) {
        float l = lo ? (float)scalar_f64(lo) : -INFINITY, h = hi ? (float)scalar_f64(hi) : INFINITY;
        const float *x = a->data;
        float *y = out->data;
        for (int64_t i = 0; i < a->count; i++) {
            float v = x[i];
            v = v < l ? l : v;
            y[i] = v > h ? h : v;
        }
    } else if (a->dtype == NN_I64) {
        int64_t l = lo ? scalar_i64(lo) : INT64_MIN, h = hi ? scalar_i64(hi) : INT64_MAX;
        const int64_t *x = a->data;
        int64_t *y = out->data;
        for (int64_t i = 0; i < a->count; i++) {
            int64_t v = x[i];
            v = v < l ? l : v;
            y[i] = v > h ? h : v;
        }
    } else {
        return err(m, "Clip on type %d", a->dtype);
    }
    return 0;
}

// MARK: - matrix product

static void sgemm(int ta, int tb, int64_t M, int64_t N, int64_t K, const float *A, int64_t lda, const float *B, int64_t ldb,
                  float beta, float *C, int64_t ldc) {
    cblas_sgemm(CblasRowMajor, ta ? CblasTrans : CblasNoTrans, tb ? CblasTrans : CblasNoTrans, (__LAPACK_int)M,
                (__LAPACK_int)N, (__LAPACK_int)K, 1.0f, A, (__LAPACK_int)lda, B, (__LAPACK_int)ldb, beta, C,
                (__LAPACK_int)ldc);
}

static int matmul(nn_model *m, const nn_tensor *a, const nn_tensor *b, nn_tensor *out) {
    if (a->dtype != NN_F32 || b->dtype != NN_F32) return err(m, "MatMul on type %d", a->dtype);
    if (a->rank < 1 || b->rank < 1) return err(m, "MatMul on a scalar");
    int ra = a->rank, rb = b->rank;
    int64_t M = ra >= 2 ? a->dims[ra - 2] : 1, K = a->dims[ra - 1];
    int64_t K2 = rb >= 2 ? b->dims[rb - 2] : b->dims[0], N = rb >= 2 ? b->dims[rb - 1] : 1;
    if (K != K2) return err(m, "MatMul inner sizes %lld and %lld", (long long)K, (long long)K2);
    int nba = ra > 2 ? ra - 2 : 0, nbb = rb > 2 ? rb - 2 : 0;
    int nb = nba > nbb ? nba : nbb;
    int64_t bd[NN_MAXRANK];
    for (int i = 0; i < nb; i++) {
        int ja = i - (nb - nba), jb = i - (nb - nbb);
        int64_t ea = ja < 0 ? 1 : a->dims[ja], eb = jb < 0 ? 1 : b->dims[jb];
        if (ea != eb && ea != 1 && eb != 1) return err(m, "MatMul batch shapes");
        bd[i] = ea == 1 ? eb : ea;
    }
    int64_t od[NN_MAXRANK];
    int orank = 0;
    for (int i = 0; i < nb; i++) od[orank++] = bd[i];
    if (ra >= 2) od[orank++] = M;
    if (rb >= 2) od[orank++] = N;
    ALLOC(out, NN_F32, orank, od);
    if (out->count == 0) return 0;
    if (K == 0) {
        memset(out->data, 0, sizeof(float) * out->count);
        return 0;
    }
    const float *A = a->data, *B = b->data;
    float *C = out->data;
    if (nbb == 0) {
        // the common case: activations [..., M, K] times weights [K, N] in one product
        int64_t rows = a->count / K;
        sgemm(0, 0, rows, N, K, A, K, B, N, 0, C, N);
        return 0;
    }
    int64_t batches = 1;
    for (int i = 0; i < nb; i++) batches *= bd[i];
    int64_t idx[NN_MAXRANK] = {0};
    for (int64_t t = 0; t < batches; t++) {
        int64_t oa = 0, ob = 0, sa = M * K, sb = K * N;
        for (int i = nb - 1; i >= 0; i--) {
            int ja = i - (nb - nba), jb = i - (nb - nbb);
            if (ja >= 0) { if (a->dims[ja] != 1) oa += idx[i] * sa; sa *= a->dims[ja]; }
            if (jb >= 0) { if (b->dims[jb] != 1) ob += idx[i] * sb; sb *= b->dims[jb]; }
        }
        sgemm(0, 0, M, N, K, A + oa, K, B + ob, N, 0, C + t * M * N, N);
        for (int i = nb - 1; i >= 0; i--) {
            if (++idx[i] < bd[i]) break;
            idx[i] = 0;
        }
    }
    return 0;
}

// MARK: - convolutions (1-D)

static int conv(nn_model *m, const nn_node *n, nn_tensor **in, int nin, nn_tensor *out) {
    const nn_tensor *x = in[0], *w = in[1], *bias = nin > 2 ? in[2] : NULL;
    if (x->dtype != NN_F32 || w->dtype != NN_F32 || x->rank != 3 || w->rank != 3) return err(m, "Conv: only 1-D float");
    int64_t B = x->dims[0], Ci = x->dims[1], L = x->dims[2];
    int64_t Co = w->dims[0], Cg = w->dims[1], K = w->dims[2], G = n->group;
    int64_t s = n->stride, d = n->dilation, p0 = n->pad0, p1 = n->pad1;
    if (K != n->kernel || Ci != Cg * G || Co % G) return err(m, "Conv shapes");
    int64_t Lo = (L + p0 + p1 - d * (K - 1) - 1) / s + 1;
    if (Lo < 0) Lo = 0;
    int64_t od[3] = {B, Co, Lo};
    ALLOC(out, NN_F32, 3, od);
    if (out->count == 0) return 0;
    const float *W = w->data;
    float *Y = out->data;
    int64_t Cog = Co / G;
    if (Cg == 1 && Cog == 1 && s == 1 && d == 1) {
        // depthwise: each channel correlated with its own filter
        float *row = malloc(sizeof(float) * (L + p0 + p1 + K));
        if (!row) return err(m, "out of memory");
        for (int64_t b = 0; b < B; b++)
            for (int64_t c = 0; c < Ci; c++) {
                memset(row, 0, sizeof(float) * (L + p0 + p1 + K));
                memcpy(row + p0, (const float *)x->data + (b * Ci + c) * L, sizeof(float) * L);
                vDSP_conv(row, 1, W + c * K, 1, Y + (b * Co + c) * Lo, 1, (vDSP_Length)Lo, (vDSP_Length)K);
            }
        free(row);
    } else {
        // im2col per group, then one product: W [Cog, Cg*K] x col [Cg*K, Lo]
        int direct = K == 1 && s == 1 && p0 == 0 && p1 == 0 && G == 1;
        size_t col_bytes = sizeof(float) * (size_t)(Cg * K * Lo);
        float *col = direct ? NULL : scratch(col_bytes);
        if (!direct && !col) return err(m, "out of memory");
        for (int64_t b = 0; b < B; b++)
            for (int64_t g = 0; g < G; g++) {
                const float *X = (const float *)x->data + (b * Ci + g * Cg) * L;
                const float *src = X;
                if (!direct) {
                    for (int64_t c = 0; c < Cg; c++)
                        for (int64_t k = 0; k < K; k++) {
                            float *dst = col + (c * K + k) * Lo;
                            const float *xr = X + c * L;
                            int64_t off = k * d - p0;
                            if (s == 1) {
                                // t in [lo, hi) reads xr[t + off] inside the input; the rest is padding
                                int64_t lo = off < 0 ? -off : 0, hi = L - off < Lo ? L - off : Lo;
                                if (hi < lo) hi = lo;
                                if (lo > Lo) lo = hi = Lo;
                                memset(dst, 0, sizeof(float) * lo);
                                memcpy(dst + lo, xr + lo + off, sizeof(float) * (hi - lo));
                                memset(dst + hi, 0, sizeof(float) * (Lo - hi));
                                continue;
                            }
                            for (int64_t t = 0; t < Lo; t++) {
                                int64_t i = t * s + off;
                                dst[t] = (i >= 0 && i < L) ? xr[i] : 0.0f;
                            }
                        }
                    src = col;
                }
                sgemm(0, 0, Cog, Lo, Cg * K, W + g * Cog * Cg * K, Cg * K, src, Lo, 0, Y + (b * Co + g * Cog) * Lo, Lo);
            }
        if (col) scratch_free(col, col_bytes);
    }
    if (bias) {
        if (bias->count != Co || bias->dtype != NN_F32) return err(m, "Conv bias");
        for (int64_t b = 0; b < B; b++)
            for (int64_t c = 0; c < Co; c++) {
                float v = ((const float *)bias->data)[c];
                vDSP_vsadd(Y + (b * Co + c) * Lo, 1, &v, Y + (b * Co + c) * Lo, 1, (vDSP_Length)Lo);
            }
    }
    return 0;
}

static int convt(nn_model *m, const nn_node *n, nn_tensor **in, int nin, nn_tensor *out) {
    const nn_tensor *x = in[0], *w = in[1], *bias = nin > 2 ? in[2] : NULL;
    if (x->dtype != NN_F32 || w->dtype != NN_F32 || x->rank != 3 || w->rank != 3) return err(m, "ConvTranspose: only 1-D float");
    if (n->group != 1) return err(m, "ConvTranspose: groups are not supported");
    int64_t B = x->dims[0], Ci = x->dims[1], L = x->dims[2];
    int64_t Co = w->dims[1], K = w->dims[2], s = n->stride, d = n->dilation, p0 = n->pad0, p1 = n->pad1;
    if (w->dims[0] != Ci || K != n->kernel) return err(m, "ConvTranspose shapes");
    int64_t Lo = s * (L - 1) + n->outpad + (K - 1) * d + 1 - p0 - p1;
    if (Lo < 0) Lo = 0;
    int64_t od[3] = {B, Co, Lo};
    ALLOC(out, NN_F32, 3, od);
    float *Y = out->data;
    memset(Y, 0, sizeof(float) * out->count);
    if (L == 0 || out->count == 0) return 0;
    size_t cols_bytes = sizeof(float) * (size_t)(Co * K * L);
    float *cols = scratch(cols_bytes);
    if (!cols) return err(m, "out of memory");
    for (int64_t b = 0; b < B; b++) {
        // cols [Co*K, L] = W^T [Co*K, Ci] x X [Ci, L], then each column added at its place
        sgemm(1, 0, Co * K, L, Ci, w->data, Co * K, (const float *)x->data + b * Ci * L, L, 0, cols, L);
        for (int64_t c = 0; c < Co; c++) {
            float *y = Y + (b * Co + c) * Lo;
            for (int64_t k = 0; k < K; k++) {
                const float *row = cols + (c * K + k) * L;
                int64_t base = k * d - p0;
                for (int64_t t = 0; t < L; t++) {
                    int64_t i = t * s + base;
                    if (i >= 0 && i < Lo) y[i] += row[t];
                }
            }
        }
    }
    scratch_free(cols, cols_bytes);
    if (bias) {
        if (bias->count != Co) return err(m, "ConvTranspose bias");
        for (int64_t b = 0; b < B; b++)
            for (int64_t c = 0; c < Co; c++) {
                float v = ((const float *)bias->data)[c];
                vDSP_vsadd(Y + (b * Co + c) * Lo, 1, &v, Y + (b * Co + c) * Lo, 1, (vDSP_Length)Lo);
            }
    }
    return 0;
}

// MARK: - normalisation

static int layernorm(nn_model *m, const nn_node *n, nn_tensor **in, int nin, nn_tensor *out) {
    const nn_tensor *x = in[0], *scale = in[1], *bias = nin > 2 ? in[2] : NULL;
    if (x->dtype != NN_F32) return err(m, "LayerNormalization on type %d", x->dtype);
    int64_t ax = norm_axis(n->axis, x->rank);
    if (ax < 0 || ax >= x->rank) return err(m, "LayerNormalization axis");
    int64_t D = 1;
    for (int i = (int)ax; i < x->rank; i++) D *= x->dims[i];
    if (scale->count != D || (bias && bias->count != D)) return err(m, "LayerNormalization: scale and bias must have the normalised size");
    if (!take(m, 0, out, NN_F32, x->rank, x->dims)) ALLOC(out, NN_F32, x->rank, x->dims);
    int64_t rows = D ? x->count / D : 0;
    const float *S = scale->data, *Bi = bias ? bias->data : NULL;
    for (int64_t r = 0; r < rows; r++) {
        const float *a = (const float *)x->data + r * D;
        float *y = (float *)out->data + r * D;
        float mean, var;
        vDSP_meanv(a, 1, &mean, (vDSP_Length)D);
        mean = -mean;
        vDSP_vsadd(a, 1, &mean, y, 1, (vDSP_Length)D);      // x - mean
        vDSP_measqv(y, 1, &var, (vDSP_Length)D);
        float inv = 1.0f / sqrtf(var + n->epsilon);
        vDSP_vsmul(y, 1, &inv, y, 1, (vDSP_Length)D);
        if (Bi) vDSP_vma(y, 1, S, 1, Bi, 1, y, 1, (vDSP_Length)D);
        else vDSP_vmul(y, 1, S, 1, y, 1, (vDSP_Length)D);
    }
    return 0;
}

static int softmax(nn_model *m, const nn_node *n, const nn_tensor *x, nn_tensor *out) {
    if (x->dtype != NN_F32) return err(m, "Softmax on type %d", x->dtype);
    int64_t ax = norm_axis(n->axis, x->rank);
    if (ax < 0 || ax >= x->rank) return err(m, "Softmax axis");
    if (!take(m, 0, out, NN_F32, x->rank, x->dims)) ALLOC(out, NN_F32, x->rank, x->dims);
    int64_t len = x->dims[ax], inner = 1, outer = 1;
    for (int i = (int)ax + 1; i < x->rank; i++) inner *= x->dims[i];
    for (int i = 0; i < ax; i++) outer *= x->dims[i];
    if (inner == 1 && len > 0 && len < (1 << 30)) {
        int ni = (int)len;
        for (int64_t o = 0; o < outer; o++) {
            const float *a = (const float *)x->data + o * len;
            float *y = (float *)out->data + o * len, mx, sum;
            vDSP_maxv(a, 1, &mx, (vDSP_Length)len);
            mx = -mx;
            vDSP_vsadd(a, 1, &mx, y, 1, (vDSP_Length)len);
            vvexpf(y, y, &ni);
            vDSP_sve(y, 1, &sum, (vDSP_Length)len);
            vDSP_vsdiv(y, 1, &sum, y, 1, (vDSP_Length)len);
        }
        return 0;
    }
    for (int64_t o = 0; o < outer; o++)
        for (int64_t j = 0; j < inner; j++) {
            const float *a = (const float *)x->data + o * len * inner + j;
            float *y = (float *)out->data + o * len * inner + j;
            float mx = -INFINITY;
            for (int64_t i = 0; i < len; i++) if (a[i * inner] > mx) mx = a[i * inner];
            float sum = 0;
            for (int64_t i = 0; i < len; i++) {
                float e = expf(a[i * inner] - mx);
                y[i * inner] = e;
                sum += e;
            }
            float inv = 1.0f / sum;
            for (int64_t i = 0; i < len; i++) y[i * inner] *= inv;
        }
    return 0;
}

// MARK: - shapes and data movement

/// Copies src (shape dims, element size es) into dst with the given source strides (in elements) per output index.
static void gather_strided(void *dst, const void *src, size_t es, int rank, const int64_t *od, const int64_t *sstride, int64_t base) {
    int64_t total = 1;
    for (int i = 0; i < rank; i++) total *= od[i];
    if (total == 0) return;
    if (rank == 0) {
        memcpy(dst, (const char *)src + base * es, es);
        return;
    }
    int64_t inner = od[rank - 1], istep = sstride[rank - 1];
    int64_t idx[NN_MAXRANK] = {0}, off = base;
    char *o = dst;
    for (int64_t t = 0; t < total; t += inner) {
        const char *s = (const char *)src + off * es;
        if (istep == 1) {
            memcpy(o, s, es * inner);
        } else if (es == 4) {
            for (int64_t i = 0; i < inner; i++) ((uint32_t *)o)[i] = *(const uint32_t *)(s + i * istep * 4);
        } else if (es == 8) {
            for (int64_t i = 0; i < inner; i++) ((uint64_t *)o)[i] = *(const uint64_t *)(s + i * istep * 8);
        } else {
            for (int64_t i = 0; i < inner; i++) memcpy(o + i * es, s + i * istep * es, es);
        }
        o += inner * es;
        for (int i = rank - 2; i >= 0; i--) {
            idx[i]++;
            off += sstride[i];
            if (idx[i] < od[i]) break;
            off -= sstride[i] * od[i];
            idx[i] = 0;
        }
    }
}

static void strides_of(const nn_tensor *t, int64_t *st) {
    int64_t s = 1;
    for (int i = t->rank - 1; i >= 0; i--) {
        st[i] = s;
        s *= t->dims[i];
    }
}

static int transpose(nn_model *m, const nn_node *n, const nn_tensor *x, nn_tensor *out) {
    int r = x->rank;
    int64_t perm[NN_MAXRANK];
    if (n->nperm) {
        if (n->nperm != r) return err(m, "Transpose perm");
        for (int i = 0; i < r; i++) perm[i] = n->perm[i];
    } else {
        for (int i = 0; i < r; i++) perm[i] = r - 1 - i;
    }
    int64_t od[NN_MAXRANK], st[NN_MAXRANK], ps[NN_MAXRANK];
    strides_of(x, st);
    for (int i = 0; i < r; i++) {
        if (perm[i] < 0 || perm[i] >= r) return err(m, "Transpose perm");
        od[i] = x->dims[perm[i]];
        ps[i] = st[perm[i]];
    }
    ALLOC(out, x->dtype, r, od);
    if (out->count == 0) return 0;
    if (x->dtype == NN_F32 && r >= 2 && perm[r - 1] == r - 2 && perm[r - 2] == r - 1) {
        int same = 1;
        for (int i = 0; i < r - 2; i++) if (perm[i] != i) same = 0;
        if (same) {
            int64_t R = x->dims[r - 2], C = x->dims[r - 1], batches = x->count / (R * C ? R * C : 1);
            for (int64_t b = 0; b < batches; b++)
                vDSP_mtrans((const float *)x->data + b * R * C, 1, (float *)out->data + b * R * C, 1, (vDSP_Length)C,
                            (vDSP_Length)R);
            return 0;
        }
    }
    gather_strided(out->data, x->data, nn_dtype_size(x->dtype), r, od, ps, 0);
    return 0;
}

static int reshape(nn_model *m, const nn_node *n, const nn_tensor *x, const nn_tensor *shape, nn_tensor *out) {
    int64_t s[NN_MAXRANK];
    int r;
    if (ints_of(m, shape, s, NN_MAXRANK, &r)) return -1;
    int64_t known = 1;
    int neg = -1;
    for (int i = 0; i < r; i++) {
        if (s[i] == 0 && !n->allowzero) {
            if (i >= x->rank) return err(m, "Reshape: 0 beyond the input's rank");
            s[i] = x->dims[i];
        }
        if (s[i] == -1) {
            if (neg >= 0) return err(m, "Reshape: two -1");
            neg = i;
        } else {
            known *= s[i];
        }
    }
    if (neg >= 0) {
        if (known == 0) return err(m, "Reshape: -1 with a zero dimension");
        s[neg] = x->count / known;
        known *= s[neg];
    }
    if (known != x->count) return err(m, "Reshape: %lld values into %lld", (long long)x->count, (long long)known);
    nn_view(out, x, r, s);
    return 0;
}

static int axes_of(nn_model *m, const nn_node *n, nn_tensor *t, int64_t *axes, int *naxes) {
    if (t) return ints_of(m, t, axes, NN_MAXRANK, naxes);
    *naxes = n->has_axes ? n->naxes : 0;
    for (int i = 0; i < *naxes; i++) axes[i] = n->axes[i];
    return 0;
}

static int unsqueeze(nn_model *m, const nn_node *n, nn_tensor **in, int nin, nn_tensor *out) {
    const nn_tensor *x = in[0];
    int64_t axes[NN_MAXRANK];
    int na;
    if (axes_of(m, n, nin > 1 ? in[1] : NULL, axes, &na)) return -1;
    int r = x->rank + na;
    if (r > NN_MAXRANK) return err(m, "Unsqueeze rank");
    int mark[NN_MAXRANK] = {0};
    for (int i = 0; i < na; i++) {
        int64_t a = norm_axis(axes[i], r);
        if (a < 0 || a >= r || mark[a]) return err(m, "Unsqueeze axes");
        mark[a] = 1;
    }
    int64_t d[NN_MAXRANK];
    for (int i = 0, j = 0; i < r; i++) d[i] = mark[i] ? 1 : x->dims[j++];
    nn_view(out, x, r, d);
    return 0;
}

static int squeeze(nn_model *m, const nn_node *n, nn_tensor **in, int nin, nn_tensor *out) {
    const nn_tensor *x = in[0];
    int64_t axes[NN_MAXRANK];
    int na;
    if (axes_of(m, n, nin > 1 ? in[1] : NULL, axes, &na)) return -1;
    int mark[NN_MAXRANK] = {0};
    if (na == 0) {
        for (int i = 0; i < x->rank; i++) mark[i] = x->dims[i] == 1;
    } else {
        for (int i = 0; i < na; i++) {
            int64_t a = norm_axis(axes[i], x->rank);
            if (a < 0 || a >= x->rank || x->dims[a] != 1) return err(m, "Squeeze axes");
            mark[a] = 1;
        }
    }
    int64_t d[NN_MAXRANK];
    int r = 0;
    for (int i = 0; i < x->rank; i++) if (!mark[i]) d[r++] = x->dims[i];
    nn_view(out, x, r, d);
    return 0;
}

static int concat(nn_model *m, const nn_node *n, nn_tensor **in, int nin, nn_tensor *out) {
    const nn_tensor *first = NULL;
    for (int k = 0; k < nin; k++) if (in[k]) { first = in[k]; break; }
    if (!first) return err(m, "Concat of nothing");
    int r = first->rank;
    int64_t ax = norm_axis(n->axis, r);
    if (ax < 0 || ax >= r) return err(m, "Concat axis");
    int64_t d[NN_MAXRANK];
    for (int i = 0; i < r; i++) d[i] = first->dims[i];
    d[ax] = 0;
    for (int k = 0; k < nin; k++) {
        if (!in[k]) continue;
        if (in[k]->rank != r || in[k]->dtype != first->dtype) return err(m, "Concat shapes");
        for (int i = 0; i < r; i++) if (i != ax && in[k]->dims[i] != first->dims[i]) return err(m, "Concat shapes");
        d[ax] += in[k]->dims[ax];
    }
    ALLOC(out, first->dtype, r, d);
    size_t es = nn_dtype_size(first->dtype);
    int64_t outer = 1, inner = 1;
    for (int i = 0; i < ax; i++) outer *= d[i];
    for (int i = (int)ax + 1; i < r; i++) inner *= d[i];
    char *o = out->data;
    for (int64_t t = 0; t < outer; t++)
        for (int k = 0; k < nin; k++) {
            if (!in[k]) continue;
            size_t chunk = (size_t)(in[k]->dims[ax] * inner) * es;
            memcpy(o, (const char *)in[k]->data + t * chunk, chunk);
            o += chunk;
        }
    return 0;
}

static int slice(nn_model *m, nn_tensor **in, int nin, nn_tensor *out) {
    const nn_tensor *x = in[0];
    int64_t st[NN_MAXRANK], en[NN_MAXRANK], ax[NN_MAXRANK], sp[NN_MAXRANK];
    int ns, ne, na, nsp;
    if (ints_of(m, in[1], st, NN_MAXRANK, &ns) || ints_of(m, in[2], en, NN_MAXRANK, &ne)) return -1;
    if (ns != ne) return err(m, "Slice starts and ends");
    if (nin > 3 && in[3]) {
        if (ints_of(m, in[3], ax, NN_MAXRANK, &na)) return -1;
    } else {
        na = ns;
        for (int i = 0; i < na; i++) ax[i] = i;
    }
    if (nin > 4 && in[4]) {
        if (ints_of(m, in[4], sp, NN_MAXRANK, &nsp)) return -1;
    } else {
        nsp = ns;
        for (int i = 0; i < nsp; i++) sp[i] = 1;
    }
    if (na != ns || nsp != ns) return err(m, "Slice inputs");
    int r = x->rank;
    int64_t from[NN_MAXRANK], step[NN_MAXRANK], od[NN_MAXRANK];
    for (int i = 0; i < r; i++) {
        from[i] = 0;
        step[i] = 1;
        od[i] = x->dims[i];
    }
    for (int k = 0; k < ns; k++) {
        int64_t a = norm_axis(ax[k], r);
        if (a < 0 || a >= r || sp[k] == 0) return err(m, "Slice axis or step");
        int64_t dim = x->dims[a], s = st[k], e = en[k], p = sp[k];
        if (s < 0) s = s < -dim ? 0 : s + dim;
        if (e < 0) e = e < -dim ? (p > 0 ? 0 : -1) : e + dim;
        if (p > 0) {
            if (s > dim) s = dim;
            if (e > dim) e = dim;
        } else {
            if (s > dim - 1) s = dim - 1;
            if (e > dim - 1) e = dim - 1;
            if (e < -1) e = -1;
        }
        int64_t len = p > 0 ? (e - s + p - 1) / p : (s - e + (-p) - 1) / (-p);
        if (len < 0) len = 0;
        from[a] = s;
        step[a] = p;
        od[a] = len;
    }
    ALLOC(out, x->dtype, r, od);
    if (out->count == 0) return 0;
    int64_t xs[NN_MAXRANK], ss[NN_MAXRANK], base = 0;
    strides_of(x, xs);
    for (int i = 0; i < r; i++) {
        base += from[i] * xs[i];
        ss[i] = step[i] * xs[i];
    }
    gather_strided(out->data, x->data, nn_dtype_size(x->dtype), r, od, ss, base);
    return 0;
}

static int gather(nn_model *m, const nn_node *n, const nn_tensor *x, const nn_tensor *ind, nn_tensor *out) {
    int r = x->rank;
    if (r < 1) return err(m, "Gather on a scalar");
    int64_t ax = norm_axis(n->has_axis ? n->axis : 0, r);
    if (ax < 0 || ax >= r) return err(m, "Gather axis");
    if (ind->dtype != NN_I64 && ind->dtype != NN_I32) return err(m, "Gather indices of type %d", ind->dtype);
    int orank = r - 1 + ind->rank;
    if (orank > NN_MAXRANK) return err(m, "Gather rank");
    int64_t od[NN_MAXRANK];
    int k = 0;
    for (int i = 0; i < ax; i++) od[k++] = x->dims[i];
    for (int i = 0; i < ind->rank; i++) od[k++] = ind->dims[i];
    for (int i = (int)ax + 1; i < r; i++) od[k++] = x->dims[i];
    ALLOC(out, x->dtype, orank, od);
    size_t es = nn_dtype_size(x->dtype);
    int64_t outer = 1, inner = 1, N = x->dims[ax];
    for (int i = 0; i < ax; i++) outer *= x->dims[i];
    for (int i = (int)ax + 1; i < r; i++) inner *= x->dims[i];
    char *o = out->data;
    for (int64_t t = 0; t < outer; t++)
        for (int64_t j = 0; j < ind->count; j++) {
            int64_t v = ind->dtype == NN_I64 ? ((const int64_t *)ind->data)[j] : ((const int32_t *)ind->data)[j];
            if (v < 0) v += N;
            if (v < 0 || v >= N) return err(m, "Gather index %lld out of %lld", (long long)v, (long long)N);
            memcpy(o, (const char *)x->data + ((t * N + v) * inner) * es, inner * es);
            o += inner * es;
        }
    return 0;
}

static int shape(nn_model *m, const nn_node *n, const nn_tensor *x, nn_tensor *out) {
    int64_t s = norm_axis(n->shape_start, x->rank), e = n->has_shape_end ? norm_axis(n->shape_end, x->rank) : x->rank;
    if (s < 0) s = 0;
    if (e > x->rank) e = x->rank;
    int64_t len = e > s ? e - s : 0;
    ALLOC(out, NN_I64, 1, &len);
    for (int64_t i = 0; i < len; i++) ((int64_t *)out->data)[i] = x->dims[s + i];
    return 0;
}

static int const_of_shape(nn_model *m, const nn_node *n, const nn_tensor *s, nn_tensor *out) {
    int64_t d[NN_MAXRANK];
    int r;
    if (ints_of(m, s, d, NN_MAXRANK, &r)) return -1;
    int dt = n->value.set ? n->value.dtype : NN_F32;
    ALLOC(out, dt, r, d);
    size_t es = nn_dtype_size(dt);
    if (!n->value.set) {
        memset(out->data, 0, es * out->count);
        return 0;
    }
    for (int64_t i = 0; i < out->count; i++) memcpy((char *)out->data + i * es, n->value.data, es);
    return 0;
}

static int range(nn_model *m, nn_tensor **in, nn_tensor *out) {
    const nn_tensor *s = in[0], *l = in[1], *d = in[2];
    if (s->dtype == NN_F32) {
        float a = (float)scalar_f64(s), b = (float)scalar_f64(l), c = (float)scalar_f64(d);
        if (c == 0) return err(m, "Range step 0");
        double nf = ceil((b - a) / c);
        int64_t n = nf > 0 ? (int64_t)nf : 0;
        ALLOC(out, NN_F32, 1, &n);
        for (int64_t i = 0; i < n; i++) ((float *)out->data)[i] = a + (float)i * c;
        return 0;
    }
    if (s->dtype != NN_I64 && s->dtype != NN_I32) return err(m, "Range of type %d", s->dtype);
    int64_t a = scalar_i64(s), b = scalar_i64(l), c = scalar_i64(d);
    if (c == 0) return err(m, "Range step 0");
    double nf = ceil((double)(b - a) / (double)c);
    int64_t n = nf > 0 ? (int64_t)nf : 0;
    ALLOC(out, s->dtype, 1, &n);
    for (int64_t i = 0; i < n; i++) {
        if (s->dtype == NN_I64) ((int64_t *)out->data)[i] = a + i * c;
        else ((int32_t *)out->data)[i] = (int32_t)(a + i * c);
    }
    return 0;
}

typedef struct {
    char *o;
    const char *x[3];
    size_t es;
} copy_ctx;

static void copy_run(void *ctx, int64_t oo, const int64_t *off, const int64_t *step, int64_t n) {
    copy_ctx *c = ctx;
    char *o = c->o + oo * c->es;
    const char *x = c->x[0] + off[0] * c->es;
    if (step[0]) memcpy(o, x, n * c->es);
    else for (int64_t i = 0; i < n; i++) memcpy(o + i * c->es, x, c->es);
}

static int expand(nn_model *m, const nn_tensor *x, const nn_tensor *s, nn_tensor *out) {
    nn_tensor shp;
    memset(&shp, 0, sizeof shp);
    int r;
    if (ints_of(m, s, shp.dims, NN_MAXRANK, &r)) return -1;
    shp.rank = r;
    const nn_tensor *ops[2] = {x, &shp};
    int64_t d[NN_MAXRANK];
    int rank;
    if (bshape(m, 2, ops, &rank, d)) return -1;
    ALLOC(out, x->dtype, rank, d);
    if (out->count == 0) return 0;
    bcast_t bc;
    bplan(&bc, rank, d, 1, ops);
    copy_ctx c = {out->data, {x->data}, nn_dtype_size(x->dtype)};
    bwalk(&bc, &c, copy_run);
    return 0;
}

static int tile(nn_model *m, const nn_tensor *x, const nn_tensor *rep, nn_tensor *out) {
    int64_t rp[NN_MAXRANK];
    int r;
    if (ints_of(m, rep, rp, NN_MAXRANK, &r) || r != x->rank) return err(m, "Tile repeats");
    int64_t od[NN_MAXRANK];
    for (int i = 0; i < r; i++) od[i] = x->dims[i] * rp[i];
    ALLOC(out, x->dtype, r, od);
    size_t es = nn_dtype_size(x->dtype);
    int64_t xs[NN_MAXRANK], idx[NN_MAXRANK] = {0};
    strides_of(x, xs);
    for (int64_t t = 0; t < out->count; t++) {
        int64_t off = 0;
        for (int i = 0; i < r; i++) off += (idx[i] % x->dims[i]) * xs[i];
        memcpy((char *)out->data + t * es, (const char *)x->data + off * es, es);
        for (int i = r - 1; i >= 0; i--) {
            if (++idx[i] < od[i]) break;
            idx[i] = 0;
        }
    }
    return 0;
}

static int pad(nn_model *m, nn_tensor **in, int nin, nn_tensor *out) {
    const nn_tensor *x = in[0];
    int64_t p[2 * NN_MAXRANK];
    int np;
    if (ints_of(m, in[1], p, 2 * NN_MAXRANK, &np)) return -1;
    if (nin > 3 && in[3]) return err(m, "Pad axes are not supported");
    int r = x->rank;
    if (np != 2 * r) return err(m, "Pad pads");
    int64_t od[NN_MAXRANK];
    for (int i = 0; i < r; i++) {
        od[i] = x->dims[i] + p[i] + p[i + r];
        if (od[i] < 0) return err(m, "Pad below zero");
    }
    ALLOC(out, x->dtype, r, od);
    size_t es = nn_dtype_size(x->dtype);
    // the fill value
    char fillv[8] = {0};
    if (nin > 2 && in[2] && in[2]->count) {
        if (in[2]->dtype != x->dtype) return err(m, "Pad value type");
        memcpy(fillv, in[2]->data, es);
    }
    int zero = 1;
    for (size_t i = 0; i < es; i++) if (fillv[i]) zero = 0;
    if (zero) memset(out->data, 0, es * out->count);
    else for (int64_t i = 0; i < out->count; i++) memcpy((char *)out->data + i * es, fillv, es);
    if (out->count == 0 || x->count == 0) return 0;
    // the overlap of the input and the output, copied row by row
    int64_t xs[NN_MAXRANK], os[NN_MAXRANK], lo[NN_MAXRANK], hi[NN_MAXRANK];
    strides_of(x, xs);
    strides_of(out, os);
    for (int i = 0; i < r; i++) {
        lo[i] = p[i] < 0 ? -p[i] : 0;                      // first input index kept
        hi[i] = x->dims[i] - (p[i + r] < 0 ? -p[i + r] : 0); // one past the last
        if (hi[i] <= lo[i]) return 0;
    }
    int64_t idx[NN_MAXRANK];
    for (int i = 0; i < r; i++) idx[i] = lo[i];
    for (;;) {
        int64_t xo = 0, oo = 0;
        for (int i = 0; i < r - 1; i++) {
            xo += idx[i] * xs[i];
            oo += (idx[i] + p[i]) * os[i];
        }
        int64_t a = lo[r - 1], n = hi[r - 1] - lo[r - 1];
        memcpy((char *)out->data + (oo + a + p[r - 1]) * es, (const char *)x->data + (xo + a) * es, n * es);
        int i = r - 2;
        for (; i >= 0; i--) {
            if (++idx[i] < hi[i]) break;
            idx[i] = lo[i];
        }
        if (i < 0) break;
    }
    return 0;
}

static void where_run(void *ctx, int64_t oo, const int64_t *off, const int64_t *step, int64_t n) {
    copy_ctx *c = ctx;
    const uint8_t *cond = (const uint8_t *)c->x[0] + off[0];
    if (c->es == 4) {
        uint32_t *o = (uint32_t *)c->o + oo;
        const uint32_t *a = (const uint32_t *)c->x[1] + off[1], *b = (const uint32_t *)c->x[2] + off[2];
        for (int64_t i = 0; i < n; i++) o[i] = cond[i * step[0]] ? a[i * step[1]] : b[i * step[2]];
        return;
    }
    if (c->es == 8) {
        uint64_t *o = (uint64_t *)c->o + oo;
        const uint64_t *a = (const uint64_t *)c->x[1] + off[1], *b = (const uint64_t *)c->x[2] + off[2];
        for (int64_t i = 0; i < n; i++) o[i] = cond[i * step[0]] ? a[i * step[1]] : b[i * step[2]];
        return;
    }
    for (int64_t i = 0; i < n; i++) {
        int k = cond[i * step[0]] ? 1 : 2;
        memcpy(c->o + (oo + i) * c->es, c->x[k] + (off[k] + i * step[k]) * c->es, c->es);
    }
}

static int where(nn_model *m, nn_tensor **in, nn_tensor *out) {
    const nn_tensor *ops[3] = {in[0], in[1], in[2]};
    if (in[0]->dtype != NN_BOOL || in[1]->dtype != in[2]->dtype) return err(m, "Where types");
    int64_t d[NN_MAXRANK];
    int rank;
    if (bshape(m, 3, ops, &rank, d)) return -1;
    if (!take(m, 1, out, in[1]->dtype, rank, d) && !take(m, 2, out, in[1]->dtype, rank, d)) ALLOC(out, in[1]->dtype, rank, d);
    if (out->count == 0) return 0;
    bcast_t bc;
    bplan(&bc, rank, d, 3, ops);
    copy_ctx c = {out->data, {in[0]->data, in[1]->data, in[2]->data}, nn_dtype_size(in[1]->dtype)};
    bwalk(&bc, &c, where_run);
    return 0;
}

static int cumsum(nn_model *m, const nn_node *n, const nn_tensor *x, const nn_tensor *axis, nn_tensor *out) {
    int64_t ax = norm_axis(scalar_i64(axis), x->rank);
    if (ax < 0 || ax >= x->rank) return err(m, "CumSum axis");
    ALLOC(out, x->dtype, x->rank, x->dims);
    int64_t len = x->dims[ax], inner = 1, outer = 1;
    for (int i = (int)ax + 1; i < x->rank; i++) inner *= x->dims[i];
    for (int i = 0; i < ax; i++) outer *= x->dims[i];
    for (int64_t o = 0; o < outer; o++)
        for (int64_t j = 0; j < inner; j++) {
            int64_t base = o * len * inner + j;
            if (x->dtype == NN_F32) {
                const float *a = (const float *)x->data + base;
                float *y = (float *)out->data + base, acc = 0;
                for (int64_t t = 0; t < len; t++) {
                    int64_t i = n->reverse ? len - 1 - t : t;
                    if (n->exclusive) { y[i * inner] = acc; acc += a[i * inner]; }
                    else { acc += a[i * inner]; y[i * inner] = acc; }
                }
            } else if (x->dtype == NN_I64) {
                const int64_t *a = (const int64_t *)x->data + base;
                int64_t *y = (int64_t *)out->data + base, acc = 0;
                for (int64_t t = 0; t < len; t++) {
                    int64_t i = n->reverse ? len - 1 - t : t;
                    if (n->exclusive) { y[i * inner] = acc; acc += a[i * inner]; }
                    else { acc += a[i * inner]; y[i * inner] = acc; }
                }
            } else {
                return err(m, "CumSum on type %d", x->dtype);
            }
        }
    return 0;
}

static int reduce(nn_model *m, const nn_node *n, nn_tensor **in, int nin, nn_tensor *out) {
    const nn_tensor *x = in[0];
    int64_t axes[NN_MAXRANK];
    int na;
    if (axes_of(m, n, nin > 1 ? in[1] : NULL, axes, &na)) return -1;
    if (na == 0 && n->noop_empty) {
        nn_view(out, x, x->rank, x->dims);
        return 0;
    }
    int r = x->rank, red[NN_MAXRANK] = {0};
    if (na == 0) for (int i = 0; i < r; i++) red[i] = 1;
    for (int i = 0; i < na; i++) {
        int64_t a = norm_axis(axes[i], r);
        if (a < 0 || a >= r) return err(m, "Reduce axes");
        red[a] = 1;
    }
    int64_t od[NN_MAXRANK], kd[NN_MAXRANK];
    int orank = 0;
    for (int i = 0; i < r; i++) {
        kd[i] = red[i] ? 1 : x->dims[i];
        if (!red[i] || n->keepdims) od[orank++] = kd[i];
    }
    if (x->dtype != NN_F32 && x->dtype != NN_I64) return err(m, "Reduce on type %d", x->dtype);
    if (n->op == OP_REDUCEMEAN && x->dtype != NN_F32) return err(m, "ReduceMean on integers");
    ALLOC(out, x->dtype, orank, od);
    int64_t cnt = out->count, per = cnt ? x->count / cnt : 0;
    size_t acc_bytes = sizeof(double) * (size_t)(cnt ? cnt : 1);
    double *acc = scratch(acc_bytes);
    if (!acc) return err(m, "out of memory");
    int mx = n->op == OP_REDUCEMAX;
    for (int64_t i = 0; i < cnt; i++) acc[i] = mx ? -INFINITY : 0;
    int64_t ks[NN_MAXRANK], idx[NN_MAXRANK] = {0}, s = 1;
    for (int i = r - 1; i >= 0; i--) {
        ks[i] = red[i] ? 0 : s;
        s *= kd[i];
    }
    int64_t o = 0;
    for (int64_t t = 0; t < x->count; t++) {
        double v = x->dtype == NN_F32 ? ((const float *)x->data)[t] : (double)((const int64_t *)x->data)[t];
        if (mx) { if (v > acc[o]) acc[o] = v; }
        else acc[o] += v;
        for (int i = r - 1; i >= 0; i--) {
            idx[i]++;
            o += ks[i];
            if (idx[i] < x->dims[i]) break;
            o -= ks[i] * x->dims[i];
            idx[i] = 0;
        }
    }
    for (int64_t i = 0; i < cnt; i++) {
        double v = acc[i];
        if (n->op == OP_REDUCEMEAN) v /= (double)per;
        if (x->dtype == NN_F32) ((float *)out->data)[i] = (float)v;
        else ((int64_t *)out->data)[i] = (int64_t)v;
    }
    scratch_free(acc, acc_bytes);
    return 0;
}

// MARK: - dispatch

static const struct { const char *name; int op; } OPS[] = {
    {"Add", OP_ADD}, {"Sub", OP_SUB}, {"Mul", OP_MUL}, {"Div", OP_DIV}, {"Pow", OP_POW}, {"Equal", OP_EQUAL},
    {"Less", OP_LESS}, {"Greater", OP_GREATER}, {"LessOrEqual", OP_LESSEQ}, {"GreaterOrEqual", OP_GREATEREQ},
    {"And", OP_AND}, {"Or", OP_OR}, {"Not", OP_NOT}, {"Erf", OP_ERF}, {"Exp", OP_EXP}, {"Sqrt", OP_SQRT},
    {"Relu", OP_RELU}, {"Floor", OP_FLOOR}, {"Sin", OP_SIN}, {"Cos", OP_COS}, {"Neg", OP_NEG}, {"Tanh", OP_TANH},
    {"Sigmoid", OP_SIGMOID}, {"Abs", OP_ABS}, {"Identity", OP_IDENTITY}, {"Cast", OP_CAST}, {"Clip", OP_CLIP},
    {"MatMul", OP_MATMUL}, {"Conv", OP_CONV}, {"ConvTranspose", OP_CONVT}, {"LayerNormalization", OP_LAYERNORM},
    {"Softmax", OP_SOFTMAX}, {"Transpose", OP_TRANSPOSE}, {"Reshape", OP_RESHAPE}, {"Unsqueeze", OP_UNSQUEEZE},
    {"Squeeze", OP_SQUEEZE}, {"Concat", OP_CONCAT}, {"Slice", OP_SLICE}, {"Gather", OP_GATHER}, {"Shape", OP_SHAPE},
    {"Constant", OP_CONSTANT}, {"ConstantOfShape", OP_CONSTOFSHAPE}, {"Range", OP_RANGE}, {"Expand", OP_EXPAND},
    {"Tile", OP_TILE}, {"Pad", OP_PAD}, {"Where", OP_WHERE}, {"CumSum", OP_CUMSUM}, {"ReduceSum", OP_REDUCESUM},
    {"ReduceMax", OP_REDUCEMAX}, {"ReduceMean", OP_REDUCEMEAN}, {"If", OP_IF},
};

int nn_op_from_name(const char *s, size_t len) {
    for (size_t i = 0; i < sizeof OPS / sizeof OPS[0]; i++)
        if (strlen(OPS[i].name) == len && !memcmp(OPS[i].name, s, len)) return OPS[i].op;
    return OP_NONE;
}

const char *nn_op_name(int op) {
    for (size_t i = 0; i < sizeof OPS / sizeof OPS[0]; i++)
        if (OPS[i].op == op) return OPS[i].name;
    return "?";
}

/// The inputs an operator needs (the rest are optional).
static int min_inputs(int op) {
    switch (op) {
    case OP_CONSTANT: return 0;
    case OP_ADD: case OP_SUB: case OP_MUL: case OP_DIV: case OP_POW: case OP_EQUAL: case OP_LESS: case OP_GREATER:
    case OP_LESSEQ: case OP_GREATEREQ: case OP_AND: case OP_OR: case OP_MATMUL: case OP_CONV: case OP_CONVT:
    case OP_LAYERNORM: case OP_RESHAPE: case OP_GATHER: case OP_EXPAND: case OP_TILE: case OP_PAD: case OP_CUMSUM:
        return 2;
    case OP_SLICE: case OP_RANGE: case OP_WHERE: return 3;
    default: return 1;
    }
}

int nn_exec(nn_model *m, nn_node *n, nn_tensor **in, nn_tensor *out) {
    m->cur_in = in;
    int need = min_inputs(n->op);
    if (n->nin < need) return err(m, "%s needs %d inputs", nn_op_name(n->op), need);
    for (int k = 0; k < need; k++)
        if (!in[k] && !(n->op == OP_CONCAT)) return err(m, "%s: input %d is missing", nn_op_name(n->op), k);
    switch (n->op) {
    case OP_ADD: case OP_SUB: case OP_MUL: case OP_DIV: case OP_POW: case OP_EQUAL: case OP_LESS: case OP_GREATER:
    case OP_LESSEQ: case OP_GREATEREQ: case OP_AND: case OP_OR:
        return binary(m, n->op, in[0], in[1], out);
    case OP_NOT: case OP_ERF: case OP_EXP: case OP_SQRT: case OP_RELU: case OP_FLOOR: case OP_SIN: case OP_COS:
    case OP_NEG: case OP_TANH: case OP_SIGMOID: case OP_ABS:
        return unary(m, n->op, in[0], out);
    case OP_IDENTITY: nn_view(out, in[0], in[0]->rank, in[0]->dims); return 0;
    case OP_CAST: return cast(m, in[0], n->to, out);
    case OP_CLIP: return clip(m, in, n->nin, out);
    case OP_MATMUL: return matmul(m, in[0], in[1], out);
    case OP_CONV: return conv(m, n, in, n->nin, out);
    case OP_CONVT: return convt(m, n, in, n->nin, out);
    case OP_LAYERNORM: return layernorm(m, n, in, n->nin, out);
    case OP_SOFTMAX: return softmax(m, n, in[0], out);
    case OP_TRANSPOSE: return transpose(m, n, in[0], out);
    case OP_RESHAPE: return reshape(m, n, in[0], in[1], out);
    case OP_UNSQUEEZE: return unsqueeze(m, n, in, n->nin, out);
    case OP_SQUEEZE: return squeeze(m, n, in, n->nin, out);
    case OP_CONCAT: return concat(m, n, in, n->nin, out);
    case OP_SLICE: return slice(m, in, n->nin, out);
    case OP_GATHER: return gather(m, n, in[0], in[1], out);
    case OP_SHAPE: return shape(m, n, in[0], out);
    case OP_CONSTOFSHAPE: return const_of_shape(m, n, in[0], out);
    case OP_RANGE: return range(m, in, out);
    case OP_EXPAND: return expand(m, in[0], in[1], out);
    case OP_TILE: return tile(m, in[0], in[1], out);
    case OP_PAD: return pad(m, in, n->nin, out);
    case OP_WHERE: return where(m, in, out);
    case OP_CUMSUM: return cumsum(m, n, in[0], in[1], out);
    case OP_REDUCESUM: case OP_REDUCEMAX: case OP_REDUCEMEAN: return reduce(m, n, in, n->nin, out);
    case OP_CONSTANT: nn_view(out, &n->value, n->value.rank, n->value.dims); return 0;
    default: return err(m, "operator %s cannot run here", nn_op_name(n->op));
    }
}
