// CNeural: reading a model (ONNX protobuf, or a prepared copy), planning when each value can be released, and
// running the graph. See nn.h.
#include "nn.h"

#include <fcntl.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

// MARK: - protobuf

int pb_varint(pb_t *r, uint64_t *v) {
    uint64_t x = 0;
    for (int s = 0; s < 64 && r->p < r->e; s += 7) {
        uint8_t b = *r->p++;
        x |= (uint64_t)(b & 0x7f) << s;
        if (!(b & 0x80)) {
            *v = x;
            return 1;
        }
    }
    return 0;
}

int pb_key(pb_t *r, uint32_t *field, uint32_t *wire) {
    uint64_t k;
    if (!pb_varint(r, &k)) return 0;
    *field = (uint32_t)(k >> 3);
    *wire = (uint32_t)(k & 7);
    return *field != 0;
}

int pb_sub(pb_t *r, pb_t *sub) {
    uint64_t n;
    if (!pb_varint(r, &n) || n > (uint64_t)(r->e - r->p)) return 0;
    sub->p = r->p;
    sub->e = r->p + n;
    r->p += n;
    return 1;
}

int pb_skip(pb_t *r, uint32_t wire) {
    uint64_t v;
    pb_t s;
    switch (wire) {
    case 0: return pb_varint(r, &v);
    case 1: if (r->e - r->p < 8) return 0; r->p += 8; return 1;
    case 2: return pb_sub(r, &s);
    case 5: if (r->e - r->p < 4) return 0; r->p += 4; return 1;
    default: return 0;
    }
}

/// Every value of a repeated numeric field, packed or not, as 64-bit patterns (fixed32 values in the low half).
static int pb_repeated(pb_t msg, uint32_t field, int fixed, uint64_t **out, size_t *n) {
    size_t cap = 0, cnt = 0;
    uint64_t *a = NULL;
    uint32_t f, w;
    while (msg.p < msg.e) {
        if (!pb_key(&msg, &f, &w)) goto bad;
        if (f != field) {
            if (!pb_skip(&msg, w)) goto bad;
            continue;
        }
        pb_t one;
        int packed = w == 2;
        if (packed) {
            if (!pb_sub(&msg, &one)) goto bad;
        } else {
            one = msg;
        }
        do {
            uint64_t v = 0;
            if (fixed == 4) {
                if (one.e - one.p < 4) goto bad;
                uint32_t u;
                memcpy(&u, one.p, 4);
                one.p += 4;
                v = u;
            } else if (fixed == 8) {
                if (one.e - one.p < 8) goto bad;
                memcpy(&v, one.p, 8);
                one.p += 8;
            } else if (!pb_varint(&one, &v)) {
                goto bad;
            }
            if (cnt == cap) {
                cap = cap ? cap * 2 : 16;
                uint64_t *na = realloc(a, cap * sizeof *a);
                if (!na) goto bad;
                a = na;
            }
            a[cnt++] = v;
        } while (packed && one.p < one.e);
        if (!packed) msg.p = one.p;
    }
    *out = a;
    *n = cnt;
    return 1;
bad:
    free(a);
    return 0;
}

// MARK: - model state

static int fail(nn_model *m, const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(m->err, sizeof m->err, fmt, ap);
    va_end(ap);
    return 0;
}

static void *own(nn_model *m, void *p) {
    if (!p) return NULL;
    if (m->nowned == m->ocap) {
        int cap = m->ocap ? m->ocap * 2 : 64;
        void **n = realloc(m->owned, sizeof(void *) * cap);
        if (!n) return NULL;
        m->owned = n;
        m->ocap = cap;
    }
    m->owned[m->nowned++] = p;
    return p;
}

static uint32_t hash_name(const char *s, size_t n) {
    uint32_t h = 2166136261u;
    for (size_t i = 0; i < n; i++) h = (h ^ (uint8_t)s[i]) * 16777619u;
    return h;
}

static int lookup(const nn_model *m, const char *s, size_t n) {
    if (!m->hcap) return -1;
    for (uint32_t i = hash_name(s, n) & (m->hcap - 1);; i = (i + 1) & (m->hcap - 1)) {
        int v = m->hash[i];
        if (v < 0) return -1;
        if (strlen(m->names[v]) == n && !memcmp(m->names[v], s, n)) return v;
    }
}

int nn_find(const nn_model *m, const char *name) { return lookup(m, name, strlen(name)); }

/// The value of this name, made if it is new.
static int intern(nn_model *m, const char *s, size_t n) {
    int v = lookup(m, s, n);
    if (v >= 0) return v;
    if (m->nvals == m->vcap) {
        int cap = m->vcap ? m->vcap * 2 : 256;
        char **names = realloc(m->names, sizeof(char *) * cap);
        if (names) m->names = names;
        nn_tensor *vals = realloc(m->vals, sizeof(nn_tensor) * cap);
        if (vals) m->vals = vals;
        unsigned char *st = realloc(m->is_static, cap);
        if (st) m->is_static = st;
        nn_graph **def = realloc(m->def, sizeof(nn_graph *) * cap);
        if (def) m->def = def;
        if (!names || !vals || !st || !def) return -1;
        m->vcap = cap;
    }
    if ((m->nvals + 1) * 2 > m->hcap) {
        int cap = m->hcap ? m->hcap * 2 : 512;
        int *h = malloc(sizeof(int) * cap);
        if (!h) return -1;
        for (int i = 0; i < cap; i++) h[i] = -1;
        for (int k = 0; k < m->nvals; k++) {
            uint32_t i = hash_name(m->names[k], strlen(m->names[k])) & (cap - 1);
            while (h[i] >= 0) i = (i + 1) & (cap - 1);
            h[i] = k;
        }
        free(m->hash);
        m->hash = h;
        m->hcap = cap;
    }
    v = m->nvals++;
    m->names[v] = malloc(n + 1);
    if (!m->names[v]) return -1;
    memcpy(m->names[v], s, n);
    m->names[v][n] = 0;
    memset(&m->vals[v], 0, sizeof(nn_tensor));
    m->is_static[v] = 0;
    m->def[v] = NULL;
    uint32_t i = hash_name(s, n) & (m->hcap - 1);
    while (m->hash[i] >= 0) i = (i + 1) & (m->hcap - 1);
    m->hash[i] = v;
    return v;
}

// MARK: - tensors

size_t nn_dtype_size(int dtype) {
    switch (dtype) {
    case NN_F32: case NN_I32: return 4;
    case NN_I64: case NN_F64: return 8;
    case NN_BOOL: case NN_U8: case NN_I8: return 1;
    default: return 0;
    }
}

/// A TensorProto as a static value. Its data is used in place when it is a prepared model's aligned weight, or a raw
/// payload that happens to be aligned; otherwise it is copied.
static int parse_tensor(nn_model *m, pb_t msg, nn_tensor *t, const uint8_t **name, size_t *name_len) {
    memset(t, 0, sizeof *t);
    t->dtype = NN_F32;
    const uint8_t *raw = NULL;
    size_t raw_len = 0;
    int has_raw = 0, has_ext = 0, external = 0;
    uint64_t ext_off = 0, ext_len = 0;
    if (name) *name = NULL, *name_len = 0;
    pb_t r = msg;
    uint32_t f, w;
    while (r.p < r.e) {
        if (!pb_key(&r, &f, &w)) return fail(m, "bad tensor");
        uint64_t v;
        pb_t s;
        if (f == 2 && w == 0) {
            if (!pb_varint(&r, &v)) return fail(m, "bad tensor");
            t->dtype = (int)v;
        } else if (f == 8 && w == 2) {
            if (!pb_sub(&r, &s)) return fail(m, "bad tensor");
            if (name) *name = s.p, *name_len = (size_t)(s.e - s.p);
        } else if (f == 9 && w == 2) {
            if (!pb_sub(&r, &s)) return fail(m, "bad tensor");
            raw = s.p;
            raw_len = (size_t)(s.e - s.p);
            has_raw = 1;
        } else if (f == 13) {
            external = 1;
            if (!pb_skip(&r, w)) return fail(m, "bad tensor");
        } else if (f == 14 && w == 0) {
            if (!pb_varint(&r, &v)) return fail(m, "bad tensor");
            if (v == 1) external = 1;
        } else if (f == 1001 && w == 0) {
            if (!pb_varint(&r, &ext_off)) return fail(m, "bad tensor");
            has_ext = 1;
        } else if (f == 1002 && w == 0) {
            if (!pb_varint(&r, &ext_len)) return fail(m, "bad tensor");
        } else if (!pb_skip(&r, w)) {
            return fail(m, "bad tensor");
        }
    }
    if (external) return fail(m, "external tensor data is not supported");
    uint64_t *dims = NULL;
    size_t nd = 0;
    if (!pb_repeated(msg, 1, 0, &dims, &nd)) return fail(m, "bad tensor dims");
    if (nd > NN_MAXRANK) {
        free(dims);
        return fail(m, "tensor of rank %zu", nd);
    }
    t->rank = (int)nd;
    t->count = 1;
    for (size_t i = 0; i < nd; i++) {
        t->dims[i] = (int64_t)dims[i];
        if (t->dims[i] < 0) {
            free(dims);
            return fail(m, "bad tensor dims");
        }
        t->count *= t->dims[i];
    }
    free(dims);
    size_t es = nn_dtype_size(t->dtype);
    if (!es) return fail(m, "tensor type %d is not supported", t->dtype);
    size_t bytes = (size_t)t->count * es;
    t->set = 1;
    if (has_ext) {
        if (ext_len != bytes || ext_off > m->blob_len || ext_len > m->blob_len - ext_off)
            return fail(m, "bad prepared tensor");
        t->data = (void *)(m->blob + ext_off);
        m->mapped_bytes += bytes;
        return 1;
    }
    if (has_raw) {
        if (raw_len != bytes) return fail(m, "tensor data of %zu bytes for %zu", raw_len, bytes);
        if (((uintptr_t)raw & 15) == 0 && bytes) {
            t->data = (void *)raw;
            m->mapped_bytes += bytes;
            return 1;
        }
        t->data = own(m, malloc(bytes ? bytes : 1));
        if (!t->data) return fail(m, "out of memory");
        memcpy(t->data, raw, bytes);
        m->copied_bytes += bytes;
        return 1;
    }
    // typed fields: float_data 4, int32_data 5, int64_data 7, double_data 10
    int field = 0, fixed = 0;
    switch (t->dtype) {
    case NN_F32: field = 4; fixed = 4; break;
    case NN_I32: case NN_BOOL: case NN_U8: case NN_I8: field = 5; break;
    case NN_I64: field = 7; break;
    case NN_F64: field = 10; fixed = 8; break;
    }
    uint64_t *vals = NULL;
    size_t nv = 0;
    if (!pb_repeated(msg, (uint32_t)field, fixed, &vals, &nv)) return fail(m, "bad tensor data");
    if ((int64_t)nv != t->count) {
        free(vals);
        return fail(m, "tensor with %zu values for %lld", nv, (long long)t->count);
    }
    t->data = own(m, malloc(bytes ? bytes : 1));
    if (!t->data) {
        free(vals);
        return fail(m, "out of memory");
    }
    for (size_t i = 0; i < nv; i++) {
        switch (t->dtype) {
        case NN_F32: { uint32_t u = (uint32_t)vals[i]; memcpy((float *)t->data + i, &u, 4); break; }
        case NN_F64: memcpy((double *)t->data + i, &vals[i], 8); break;
        case NN_I64: ((int64_t *)t->data)[i] = (int64_t)vals[i]; break;
        case NN_I32: ((int32_t *)t->data)[i] = (int32_t)vals[i]; break;
        default: ((uint8_t *)t->data)[i] = (uint8_t)vals[i]; break;
        }
    }
    m->copied_bytes += bytes;
    free(vals);
    return 1;
}

static int static_value(nn_model *m, int v, const nn_tensor *t) {
    m->vals[v] = *t;
    m->vals[v].buf = NULL;
    m->is_static[v] = 1;
    m->def[v] = NULL;
    return 1;
}

// MARK: - graphs

static int parse_graph(nn_model *m, pb_t msg, nn_graph *g, int is_main);

typedef struct {
    const uint8_t *name;
    size_t name_len;
    int type;
    float f;
    int64_t i;
    const uint8_t *s;
    size_t s_len;
    pb_t t, g, msg;
    int has_t, has_g;
} attr_t;

static int name_is(const attr_t *a, const char *s) { return strlen(s) == a->name_len && !memcmp(a->name, s, a->name_len); }

static int parse_attr(nn_model *m, pb_t msg, attr_t *a) {
    memset(a, 0, sizeof *a);
    a->msg = msg;
    uint32_t f, w;
    while (msg.p < msg.e) {
        if (!pb_key(&msg, &f, &w)) return fail(m, "bad attribute");
        pb_t s;
        uint64_t v;
        if (f == 1 && w == 2) {
            if (!pb_sub(&msg, &s)) return fail(m, "bad attribute");
            a->name = s.p;
            a->name_len = (size_t)(s.e - s.p);
        } else if (f == 2 && w == 5) {
            if (msg.e - msg.p < 4) return fail(m, "bad attribute");
            memcpy(&a->f, msg.p, 4);
            msg.p += 4;
        } else if (f == 3 && w == 0) {
            if (!pb_varint(&msg, &v)) return fail(m, "bad attribute");
            a->i = (int64_t)v;
        } else if (f == 4 && w == 2) {
            if (!pb_sub(&msg, &s)) return fail(m, "bad attribute");
            a->s = s.p;
            a->s_len = (size_t)(s.e - s.p);
        } else if (f == 5 && w == 2) {
            if (!pb_sub(&msg, &a->t)) return fail(m, "bad attribute");
            a->has_t = 1;
        } else if (f == 6 && w == 2) {
            if (!pb_sub(&msg, &a->g)) return fail(m, "bad attribute");
            a->has_g = 1;
        } else if (f == 20 && w == 0) {
            if (!pb_varint(&msg, &v)) return fail(m, "bad attribute");
            a->type = (int)v;
        } else if (!pb_skip(&msg, w)) {
            return fail(m, "bad attribute");
        }
    }
    return 1;
}

/// The attribute's ints (field 8), at most max of them.
static int attr_ints(nn_model *m, const attr_t *a, int64_t *out, int max, int *n) {
    uint64_t *v = NULL;
    size_t cnt = 0;
    if (!pb_repeated(a->msg, 8, 0, &v, &cnt)) return fail(m, "bad attribute");
    if ((int)cnt > max) {
        free(v);
        return fail(m, "attribute %.*s has %zu values", (int)a->name_len, a->name, cnt);
    }
    for (size_t k = 0; k < cnt; k++) out[k] = (int64_t)v[k];
    *n = (int)cnt;
    free(v);
    return 1;
}

static int one_int(nn_model *m, const attr_t *a, int64_t *out) {
    int64_t v[NN_MAXRANK];
    int n;
    if (!attr_ints(m, a, v, NN_MAXRANK, &n)) return 0;
    if (n != 1) return fail(m, "%.*s: only 1-D convolutions are supported", (int)a->name_len, a->name);
    *out = v[0];
    return 1;
}

static int set_attr(nn_model *m, nn_node *n, const attr_t *a) {
    int op = n->op;
    int k;
    if (op == OP_CONV || op == OP_CONVT) {
        if (name_is(a, "kernel_shape")) return one_int(m, a, &n->kernel);
        if (name_is(a, "strides")) return one_int(m, a, &n->stride);
        if (name_is(a, "dilations")) return one_int(m, a, &n->dilation);
        if (name_is(a, "output_padding")) return one_int(m, a, &n->outpad);
        if (name_is(a, "group")) { n->group = a->i; return 1; }
        if (name_is(a, "pads")) {
            int64_t p[4];
            if (!attr_ints(m, a, p, 4, &k)) return 0;
            if (k != 2) return fail(m, "only 1-D convolutions are supported");
            n->pad0 = p[0];
            n->pad1 = p[1];
            return 1;
        }
        if (name_is(a, "auto_pad")) {
            if (a->s_len && !(a->s_len == 6 && !memcmp(a->s, "NOTSET", 6))) return fail(m, "auto_pad is not supported");
            return 1;
        }
        if (name_is(a, "output_shape")) return fail(m, "ConvTranspose output_shape is not supported");
    }
    if (name_is(a, "axis")) { n->axis = a->i; n->has_axis = 1; return 1; }
    if (name_is(a, "epsilon")) { n->epsilon = a->f; return 1; }
    if (name_is(a, "to")) { n->to = (int)a->i; return 1; }
    if (name_is(a, "keepdims")) { n->keepdims = (int)a->i; return 1; }
    if (name_is(a, "noop_with_empty_axes")) { n->noop_empty = (int)a->i; return 1; }
    if (name_is(a, "exclusive")) { n->exclusive = (int)a->i; return 1; }
    if (name_is(a, "reverse")) { n->reverse = (int)a->i; return 1; }
    if (name_is(a, "allowzero")) { n->allowzero = (int)a->i; return 1; }
    if (name_is(a, "start") && op == OP_SHAPE) { n->shape_start = a->i; return 1; }
    if (name_is(a, "end") && op == OP_SHAPE) { n->shape_end = a->i; n->has_shape_end = 1; return 1; }
    if (name_is(a, "perm")) return attr_ints(m, a, n->perm, NN_MAXRANK, &n->nperm);
    if (name_is(a, "axes")) {
        n->has_axes = 1;
        return attr_ints(m, a, n->axes, NN_MAXRANK, &n->naxes);
    }
    if (name_is(a, "mode")) {
        if (!(a->s_len == 8 && !memcmp(a->s, "constant", 8))) return fail(m, "Pad mode %.*s is not supported", (int)a->s_len, a->s);
        return 1;
    }
    if (name_is(a, "stash_type")) return 1;   // LayerNormalization computes in float here as in ONNX Runtime's CPU kernel
    if (name_is(a, "value") && a->has_t) {
        if (!parse_tensor(m, a->t, &n->value, NULL, NULL)) return 0;
        n->value.buf = NULL;
        return 1;
    }
    if (op == OP_CONSTANT) {
        nn_tensor *t = &n->value;
        memset(t, 0, sizeof *t);
        t->set = 1;
        if (name_is(a, "value_float")) {
            float *p = own(m, malloc(4));
            if (!p) return fail(m, "out of memory");
            *p = a->f;
            t->dtype = NN_F32; t->count = 1; t->data = p;
            return 1;
        }
        if (name_is(a, "value_int")) {
            int64_t *p = own(m, malloc(8));
            if (!p) return fail(m, "out of memory");
            *p = a->i;
            t->dtype = NN_I64; t->count = 1; t->data = p;
            return 1;
        }
        if (name_is(a, "value_ints")) {
            uint64_t *v = NULL;
            size_t cnt = 0;
            if (!pb_repeated(a->msg, 8, 0, &v, &cnt)) return fail(m, "bad attribute");
            int64_t *p = own(m, malloc(8 * (cnt ? cnt : 1)));
            if (!p) { free(v); return fail(m, "out of memory"); }
            for (size_t i = 0; i < cnt; i++) p[i] = (int64_t)v[i];
            free(v);
            t->dtype = NN_I64; t->rank = 1; t->dims[0] = (int64_t)cnt; t->count = (int64_t)cnt; t->data = p;
            return 1;
        }
        if (name_is(a, "value_floats")) {
            uint64_t *v = NULL;
            size_t cnt = 0;
            if (!pb_repeated(a->msg, 7, 4, &v, &cnt)) return fail(m, "bad attribute");
            float *p = own(m, malloc(4 * (cnt ? cnt : 1)));
            if (!p) { free(v); return fail(m, "out of memory"); }
            for (size_t i = 0; i < cnt; i++) { uint32_t u = (uint32_t)v[i]; memcpy(p + i, &u, 4); }
            free(v);
            t->dtype = NN_F32; t->rank = 1; t->dims[0] = (int64_t)cnt; t->count = (int64_t)cnt; t->data = p;
            return 1;
        }
        return fail(m, "Constant %.*s is not supported", (int)a->name_len, a->name);
    }
    if (op == OP_IF && (name_is(a, "then_branch") || name_is(a, "else_branch"))) {
        if (!a->has_g) return fail(m, "If without a graph");
        nn_graph *g = calloc(1, sizeof *g);
        if (!g || !own(m, g)) return fail(m, "out of memory");
        if (name_is(a, "then_branch")) n->then_g = g; else n->else_g = g;
        return parse_graph(m, a->g, g, 0);
    }
    return fail(m, "%s: attribute %.*s is not supported", nn_op_name(op), (int)a->name_len, a->name);
}

static int parse_node(nn_model *m, pb_t msg, nn_node *n, nn_graph *g) {
    memset(n, 0, sizeof *n);
    n->group = 1;
    n->stride = 1;
    n->dilation = 1;
    n->epsilon = 1e-5f;
    n->keepdims = 1;
    n->axis = 0;
    n->to = 0;
    // pass 1: names, op type and domain
    pb_t r = msg;
    uint32_t f, w;
    const uint8_t *op = NULL, *dom = NULL;
    size_t op_len = 0, dom_len = 0;
    int nin = 0, nout = 0;
    while (r.p < r.e) {
        if (!pb_key(&r, &f, &w)) return fail(m, "bad node");
        pb_t s;
        if (w == 2 && (f == 1 || f == 2 || f == 4 || f == 7)) {
            if (!pb_sub(&r, &s)) return fail(m, "bad node");
            if (f == 1) nin++;
            else if (f == 2) nout++;
            else if (f == 4) op = s.p, op_len = (size_t)(s.e - s.p);
            else dom = s.p, dom_len = (size_t)(s.e - s.p);
        } else if (!pb_skip(&r, w)) {
            return fail(m, "bad node");
        }
    }
    if (dom_len && !(dom_len == 7 && !memcmp(dom, "ai.onnx", 7)))
        return fail(m, "operator domain %.*s is not supported", (int)dom_len, dom);
    n->op = nn_op_from_name((const char *)op, op_len);
    if (n->op == OP_NONE) return fail(m, "operator %.*s is not supported", (int)op_len, op ? (const char *)op : "");
    if (n->op == OP_LAYERNORM) n->axis = -1;
    if (n->op == OP_SOFTMAX) n->axis = -1;
    n->nin = nin;
    n->nout = nout;
    n->in = own(m, malloc(sizeof(int) * (nin + 1)));
    n->out = own(m, malloc(sizeof(int) * (nout + 1)));
    if (!n->in || !n->out) return fail(m, "out of memory");
    // pass 2: inputs, outputs, attributes
    r = msg;
    int ki = 0, ko = 0;
    while (r.p < r.e) {
        if (!pb_key(&r, &f, &w)) return fail(m, "bad node");
        pb_t s;
        if (w == 2 && (f == 1 || f == 2)) {
            if (!pb_sub(&r, &s)) return fail(m, "bad node");
            size_t len = (size_t)(s.e - s.p);
            if (f == 1) {
                n->in[ki++] = len ? intern(m, (const char *)s.p, len) : -1;
                if (len && n->in[ki - 1] < 0) return fail(m, "out of memory");
            } else {
                int v = intern(m, (const char *)s.p, len);
                if (v < 0) return fail(m, "out of memory");
                if (m->is_static[v] || m->def[v]) return fail(m, "value %s is made twice", m->names[v]);
                m->def[v] = g;
                n->out[ko++] = v;
            }
        } else if (w == 2 && f == 5) {
            if (!pb_sub(&r, &s)) return fail(m, "bad node");
            attr_t a;
            if (!parse_attr(m, s, &a) || !set_attr(m, n, &a)) return 0;
        } else if (!pb_skip(&r, w)) {
            return fail(m, "bad node");
        }
    }
    if (n->op != OP_IF && nout != 1) return fail(m, "%s with %d outputs", nn_op_name(n->op), nout);
    if (n->op == OP_IF && (!n->then_g || !n->else_g || n->then_g->noutputs != nout || n->else_g->noutputs != nout))
        return fail(m, "If branches do not match its outputs");
    if ((n->op == OP_CONV || n->op == OP_CONVT) && (n->kernel <= 0 || n->stride <= 0 || n->dilation <= 0 || n->group <= 0))
        return fail(m, "bad convolution attributes");
    if (n->op == OP_CONSTANT) {
        if (!n->value.set) return fail(m, "Constant without a value");
        static_value(m, n->out[0], &n->value);
        n->folded = 1;
    }
    return 1;
}

static int value_info_name(nn_model *m, pb_t msg, const uint8_t **name, size_t *len, int *elem) {
    *name = NULL;
    *len = 0;
    *elem = 0;
    uint32_t f, w;
    while (msg.p < msg.e) {
        if (!pb_key(&msg, &f, &w)) return fail(m, "bad value info");
        pb_t s;
        if (f == 1 && w == 2) {
            if (!pb_sub(&msg, &s)) return fail(m, "bad value info");
            *name = s.p;
            *len = (size_t)(s.e - s.p);
        } else if (f == 2 && w == 2) {
            // TypeProto { tensor_type = 1 { elem_type = 1 } }
            if (!pb_sub(&msg, &s)) return fail(m, "bad value info");
            uint32_t f2, w2;
            while (s.p < s.e) {
                if (!pb_key(&s, &f2, &w2)) return fail(m, "bad value info");
                pb_t tt;
                if (f2 == 1 && w2 == 2) {
                    if (!pb_sub(&s, &tt)) return fail(m, "bad value info");
                    uint32_t f3, w3;
                    while (tt.p < tt.e) {
                        if (!pb_key(&tt, &f3, &w3)) return fail(m, "bad value info");
                        uint64_t v;
                        if (f3 == 1 && w3 == 0) {
                            if (!pb_varint(&tt, &v)) return fail(m, "bad value info");
                            *elem = (int)v;
                        } else if (!pb_skip(&tt, w3)) {
                            return fail(m, "bad value info");
                        }
                    }
                } else if (!pb_skip(&s, w2)) {
                    return fail(m, "bad value info");
                }
            }
        } else if (!pb_skip(&msg, w)) {
            return fail(m, "bad value info");
        }
    }
    return 1;
}

static int parse_graph(nn_model *m, pb_t msg, nn_graph *g, int is_main) {
    uint32_t f, w;
    pb_t r = msg;
    int nnodes = 0, nout = 0, nin = 0;
    // pass 1: initializers (static values) and counts
    while (r.p < r.e) {
        if (!pb_key(&r, &f, &w)) return fail(m, "bad graph");
        pb_t s;
        if (w == 2 && (f == 1 || f == 5 || f == 11 || f == 12 || f == 15)) {
            if (!pb_sub(&r, &s)) return fail(m, "bad graph");
            if (f == 1) nnodes++;
            else if (f == 11) nin++;
            else if (f == 12) nout++;
            else if (f == 15) return fail(m, "sparse initializers are not supported");
            else {
                nn_tensor t;
                const uint8_t *name;
                size_t len;
                if (!parse_tensor(m, s, &t, &name, &len)) return 0;
                int v = intern(m, (const char *)name, len);
                if (v < 0) return fail(m, "out of memory");
                static_value(m, v, &t);
            }
        } else if (!pb_skip(&r, w)) {
            return fail(m, "bad graph");
        }
    }
    g->nodes = own(m, calloc(nnodes + 1, sizeof(nn_node)));
    g->outputs = own(m, malloc(sizeof(int) * (nout + 1)));
    if (!g->nodes || !g->outputs) return fail(m, "out of memory");
    if (is_main) {
        m->inputs = own(m, malloc(sizeof(int) * (nin + 1)));
        m->input_dtype = own(m, malloc(sizeof(int) * (nin + 1)));
        if (!m->inputs || !m->input_dtype) return fail(m, "out of memory");
    }
    // pass 2: inputs, then nodes in order, then outputs
    r = msg;
    while (r.p < r.e) {
        if (!pb_key(&r, &f, &w)) return fail(m, "bad graph");
        pb_t s;
        if (w == 2 && f == 11) {
            if (!pb_sub(&r, &s)) return fail(m, "bad graph");
            const uint8_t *name;
            size_t len;
            int elem;
            if (!value_info_name(m, s, &name, &len, &elem)) return 0;
            if (!is_main) return fail(m, "subgraph inputs are not supported");
            int v = intern(m, (const char *)name, len);
            if (v < 0) return fail(m, "out of memory");
            if (m->is_static[v]) continue;    // an initializer also listed as an input (older IR versions)
            m->def[v] = g;
            m->inputs[m->ninputs] = v;
            m->input_dtype[m->ninputs++] = elem;
        } else if (w == 2 && f == 1) {
            if (!pb_sub(&r, &s)) return fail(m, "bad graph");
            if (!parse_node(m, s, &g->nodes[g->nnodes], g)) return 0;
            g->nnodes++;
        } else if (!pb_skip(&r, w)) {
            return fail(m, "bad graph");
        }
    }
    r = msg;
    while (r.p < r.e) {
        if (!pb_key(&r, &f, &w)) return fail(m, "bad graph");
        pb_t s;
        if (w == 2 && f == 12) {
            if (!pb_sub(&r, &s)) return fail(m, "bad graph");
            const uint8_t *name;
            size_t len;
            int elem;
            if (!value_info_name(m, s, &name, &len, &elem)) return 0;
            int v = lookup(m, (const char *)name, len);
            if (v < 0) return fail(m, "graph output %.*s is not made", (int)len, name);
            g->outputs[g->noutputs++] = v;
        } else if (!pb_skip(&r, w)) {
            return fail(m, "bad graph");
        }
    }
    return 1;
}

// MARK: - folding and planning

/// Nodes whose inputs are all constant are computed once now; their results (up to 1 MB) become constants.
static int fold(nn_model *m) {
    nn_graph *g = &m->main;
    for (int i = 0; i < g->nnodes; i++) {
        nn_node *n = &g->nodes[i];
        if (n->folded || n->op == OP_IF) continue;
        int ok = 1;
        nn_tensor *in[64];
        if (n->nin > 64) continue;
        for (int k = 0; k < n->nin; k++) {
            if (n->in[k] < 0) { in[k] = NULL; continue; }
            if (!m->is_static[n->in[k]]) { ok = 0; break; }
            in[k] = &m->vals[n->in[k]];
        }
        if (!ok) continue;
        nn_tensor out;
        memset(&out, 0, sizeof out);
        m->donor = 0;
        if (nn_exec(m, n, in, &out) != 0) return fail(m, "%s (folding %s): %s", nn_op_name(n->op), m->names[n->out[0]], m->err);
        size_t bytes = (size_t)out.count * nn_dtype_size(out.dtype);
        if (bytes > (1 << 20)) {
            nn_release(&out);
            continue;
        }
        if (out.buf) {
            own(m, out.buf->data);
            free(out.buf);
            out.buf = NULL;
        }
        static_value(m, n->out[0], &out);
        n->folded = 1;
    }
    return 1;
}

typedef struct {
    nn_model *m;
    nn_graph *g;
    int *last;
    int node;
} use_ctx;

static void note_use(use_ctx *c, int v) {
    if (v >= 0 && c->m->def[v] == c->g) c->last[v] = c->node;
}

static void note_graph_uses(use_ctx *c, const nn_graph *sub) {
    for (int i = 0; i < sub->nnodes; i++) {
        const nn_node *n = &sub->nodes[i];
        for (int k = 0; k < n->nin; k++) note_use(c, n->in[k]);
        if (n->then_g) note_graph_uses(c, n->then_g);
        if (n->else_g) note_graph_uses(c, n->else_g);
    }
    for (int k = 0; k < sub->noutputs; k++) note_use(c, sub->outputs[k]);
}

/// For each node, the values it is the last to need; checks that every input is made before it is used.
static int plan(nn_model *m, nn_graph *g, unsigned char *made) {
    int *last = malloc(sizeof(int) * (m->nvals + 1));
    if (!last) return fail(m, "out of memory");
    for (int v = 0; v < m->nvals; v++) last[v] = -1;
    use_ctx c = {m, g, last, 0};
    for (int i = 0; i < g->nnodes; i++) {
        nn_node *n = &g->nodes[i];
        if (n->folded) continue;
        for (int k = 0; k < n->nin; k++) {
            int v = n->in[k];
            if (v >= 0 && !m->is_static[v] && !made[v]) {
                free(last);
                return fail(m, "%s uses %s before it is made", nn_op_name(n->op), m->names[v]);
            }
        }
        if (n->op == OP_IF) {
            if (!plan(m, n->then_g, made) || !plan(m, n->else_g, made)) { free(last); return 0; }
        }
        c.node = i;
        for (int k = 0; k < n->nin; k++) note_use(&c, n->in[k]);
        if (n->then_g) note_graph_uses(&c, n->then_g);
        if (n->else_g) note_graph_uses(&c, n->else_g);
        for (int k = 0; k < n->nout; k++) {
            made[n->out[k]] = 1;
            if (last[n->out[k]] < 0) last[n->out[k]] = i;
        }
    }
    for (int k = 0; k < g->noutputs; k++) {
        int v = g->outputs[k];
        if (!m->is_static[v] && !made[v]) { free(last); return fail(m, "graph output %s is not made", m->names[v]); }
        last[v] = -2;   // kept: the graph's result
    }
    int *count = calloc(g->nnodes + 1, sizeof(int));
    if (!count) { free(last); return fail(m, "out of memory"); }
    for (int v = 0; v < m->nvals; v++)
        if (last[v] >= 0 && m->def[v] == g && !m->is_static[v]) count[last[v]]++;
    for (int i = 0; i < g->nnodes; i++) {
        g->nodes[i].release = own(m, malloc(sizeof(int) * (count[i] + 1)));
        if (!g->nodes[i].release) { free(last); free(count); return fail(m, "out of memory"); }
        g->nodes[i].nrelease = 0;
    }
    for (int v = 0; v < m->nvals; v++)
        if (last[v] >= 0 && m->def[v] == g && !m->is_static[v]) {
            nn_node *n = &g->nodes[last[v]];
            n->release[n->nrelease++] = v;
        }
    for (int i = 0; i < g->nnodes; i++) {
        nn_node *n = &g->nodes[i];
        n->donatable = 0;
        if (n->op == OP_IF) continue;
        for (int k = 0; k < n->nin && k < 32; k++) {
            int v = n->in[k], once = 1;
            if (v < 0 || m->is_static[v] || m->def[v] != g || last[v] != i) continue;
            for (int j = 0; j < n->nin; j++) if (j != k && n->in[j] == v) once = 0;
            if (once) n->donatable |= 1u << k;
        }
    }
    free(count);
    free(last);
    return 1;
}

// MARK: - loading

void nn_free(nn_model *m) {
    if (!m) return;
    if (m->vals)
        for (int v = 0; v < m->nvals; v++)
            if (!m->is_static[v]) nn_release(&m->vals[v]);
    for (int i = 0; i < m->nowned; i++) free(m->owned[i]);
    free(m->owned);
    if (m->names)
        for (int v = 0; v < m->nvals; v++) free(m->names[v]);
    free(m->names);
    free(m->vals);
    free(m->is_static);
    free(m->def);
    free(m->hash);
    if (m->map) munmap((void *)m->map, m->map_len);
    free(m);
}

nn_model *nn_load(const char *path, char *err, size_t errlen) {
    nn_model *m = calloc(1, sizeof *m);
    if (!m) {
        snprintf(err, errlen, "out of memory");
        return NULL;
    }
    int fd = open(path, O_RDONLY);
    struct stat st;
    if (fd < 0 || fstat(fd, &st) != 0 || st.st_size < 16) {
        if (fd >= 0) close(fd);
        snprintf(err, errlen, "cannot read %s", path);
        free(m);
        return NULL;
    }
    m->map_len = (size_t)st.st_size;
    void *map = mmap(NULL, m->map_len, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (map == MAP_FAILED) {
        snprintf(err, errlen, "cannot map %s", path);
        free(m);
        return NULL;
    }
    m->map = map;
    pb_t model = {m->map, m->map + m->map_len};
    if (m->map_len >= sizeof(nn_fnm_header) && !memcmp(m->map, NN_FNM_MAGIC, 8)) {
        nn_fnm_header h;
        memcpy(&h, m->map, sizeof h);
        if (h.version != 1 || h.proto_off > m->map_len || h.proto_len > m->map_len - h.proto_off ||
            h.blob_off > m->map_len || h.blob_len > m->map_len - h.blob_off || (h.blob_off & 63)) {
            snprintf(err, errlen, "bad prepared model %s", path);
            nn_free(m);
            return NULL;
        }
        model.p = m->map + h.proto_off;
        model.e = model.p + h.proto_len;
        m->blob = m->map + h.blob_off;
        m->blob_len = h.blob_len;
    }
    // ModelProto { graph = 7, opset_import = 8 }
    pb_t graph = {NULL, NULL};
    uint32_t f, w;
    int ok = 1;
    pb_t r = model;
    while (r.p < r.e) {
        if (!pb_key(&r, &f, &w)) { ok = fail(m, "not an ONNX model"); break; }
        if (f == 7 && w == 2) {
            if (!pb_sub(&r, &graph)) { ok = fail(m, "not an ONNX model"); break; }
        } else if (f == 8 && w == 2) {
            pb_t s, d = {NULL, NULL};
            if (!pb_sub(&r, &s)) { ok = fail(m, "not an ONNX model"); break; }
            uint32_t f2, w2;
            while (s.p < s.e && pb_key(&s, &f2, &w2)) {
                if (f2 == 1 && w2 == 2) pb_sub(&s, &d);
                else if (!pb_skip(&s, w2)) break;
            }
            if (d.p && d.e > d.p && !(d.e - d.p == 7 && !memcmp(d.p, "ai.onnx", 7))) {
                ok = fail(m, "operator set %.*s is not supported", (int)(d.e - d.p), d.p);
                break;
            }
        } else if (!pb_skip(&r, w)) {
            ok = fail(m, "not an ONNX model");
            break;
        }
    }
    if (ok && !graph.p) ok = fail(m, "the model has no graph");
    if (ok) ok = parse_graph(m, graph, &m->main, 1);
    if (ok) ok = fold(m);
    unsigned char *made = ok ? calloc(m->nvals + 1, 1) : NULL;
    if (ok && !made) ok = fail(m, "out of memory");
    if (ok) {
        for (int k = 0; k < m->ninputs; k++) made[m->inputs[k]] = 1;
        ok = plan(m, &m->main, made);
    }
    free(made);
    if (!ok) {
        snprintf(err, errlen, "%s", m->err);
        nn_free(m);
        return NULL;
    }
    return m;
}

// MARK: - running

static int run_graph(nn_model *m, nn_graph *g);

static int run_if(nn_model *m, nn_node *n, nn_tensor *cond) {
    if (!cond || cond->count != 1) return fail(m, "If condition is not one value"), -1;
    int c;
    switch (cond->dtype) {
    case NN_BOOL: case NN_U8: case NN_I8: c = ((uint8_t *)cond->data)[0] != 0; break;
    case NN_I32: c = ((int32_t *)cond->data)[0] != 0; break;
    case NN_I64: c = ((int64_t *)cond->data)[0] != 0; break;
    case NN_F32: c = ((float *)cond->data)[0] != 0; break;
    default: return fail(m, "If condition type"), -1;
    }
    nn_graph *b = c ? n->then_g : n->else_g;
    if (run_graph(m, b) != 0) return -1;
    for (int k = 0; k < n->nout; k++) {
        nn_tensor *src = &m->vals[b->outputs[k]];
        m->vals[n->out[k]] = *src;
        if (src->buf) src->buf->refs++;
    }
    for (int k = 0; k < b->noutputs; k++)
        if (m->def[b->outputs[k]] == b) nn_release(&m->vals[b->outputs[k]]);
    return 0;
}

#ifdef NN_PROFILE
// Measurements (build with -DNN_PROFILE): the time spent in each operator, and the bytes of live tensors (nn_ops.c).
#include <time.h>
double nn_prof_time[OP_COUNT];
long nn_prof_count[OP_COUNT];
static double prof_now(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + ts.tv_nsec * 1e-9;
}
#endif

static int run_graph(nn_model *m, nn_graph *g) {
    nn_tensor *small[16];
    for (int i = 0; i < g->nnodes; i++) {
        nn_node *n = &g->nodes[i];
        if (n->folded) continue;
        nn_tensor **in = n->nin <= 16 ? small : malloc(sizeof(nn_tensor *) * n->nin);
        if (!in) return fail(m, "out of memory"), -1;
        for (int k = 0; k < n->nin; k++) {
            in[k] = n->in[k] < 0 ? NULL : &m->vals[n->in[k]];
            if (in[k] && !in[k]->set) {
                fail(m, "%s: input %s has no value", nn_op_name(n->op), m->names[n->in[k]]);
                if (in != small) free(in);
                return -1;
            }
        }
        int rc;
        if (n->op == OP_IF) {
            rc = run_if(m, n, in[0]);
        } else {
            nn_tensor out;
            memset(&out, 0, sizeof out);
            m->err[0] = 0;
            m->donor = 0;
            for (int k = 0; k < n->nin && k < 32; k++)
                if ((n->donatable >> k & 1) && in[k] && in[k]->buf && in[k]->buf->refs == 1 && in[k]->data == in[k]->buf->data)
                    m->donor |= 1u << k;
#ifdef NN_PROFILE
            double t0 = prof_now();
#endif
            rc = nn_exec(m, n, in, &out);
#ifdef NN_PROFILE
            nn_prof_time[n->op] += prof_now() - t0;
            nn_prof_count[n->op]++;
#endif
            if (rc == 0) m->vals[n->out[0]] = out;
            else {
                char e[256];
                snprintf(e, sizeof e, "%s", m->err);
                fail(m, "%s (%s): %s", nn_op_name(n->op), m->names[n->out[0]], e);
            }
        }
        if (in != small) free(in);
        if (rc != 0) return -1;
        for (int k = 0; k < n->nrelease; k++) nn_release(&m->vals[n->release[k]]);
    }
    return 0;
}

int nn_run(nn_model *m, const nn_tensor *inputs, nn_tensor *outputs) {
    for (int k = 0; k < m->ninputs; k++) {
        nn_tensor *v = &m->vals[m->inputs[k]];
        *v = inputs[k];
        v->buf = NULL;       // the caller's (an input left unset is one the graph must not need)
    }
    int rc = run_graph(m, &m->main);
    for (int k = 0; k < m->main.noutputs && rc == 0; k++) {
        nn_tensor *v = &m->vals[m->main.outputs[k]];
        outputs[k] = *v;
        if (v->buf) v->buf->refs++;
    }
    // what is left (the outputs' own references, inputs, anything after a failure)
    for (int v = 0; v < m->nvals; v++)
        if (!m->is_static[v] && m->vals[v].set) nn_release(&m->vals[v]);
    return rc;
}
