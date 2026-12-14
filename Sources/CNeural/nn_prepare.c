// CNeural: the prepared copy of a model (see nn_fnm_header in nn.h). An .onnx file's weights lie at whatever offset
// protobuf put them (most of them not even 4-byte aligned), so using them in place is not possible; the prepared
// copy moves each one to a 64-byte boundary of its own section, so that a voice uses its weights where they lie in
// the mapped file instead of copying them into memory of its own.
#include "nn.h"

#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

typedef struct {
    uint8_t *p;
    size_t n, cap;
    int bad;
} wbuf;

static void put(wbuf *b, const void *d, size_t n) {
    if (b->bad) return;
    if (b->n + n > b->cap) {
        size_t cap = (b->n + n) * 2 + 4096;
        uint8_t *q = realloc(b->p, cap);
        if (!q) {
            b->bad = 1;
            return;
        }
        b->p = q;
        b->cap = cap;
    }
    memcpy(b->p + b->n, d, n);
    b->n += n;
}

static void put_varint(wbuf *b, uint64_t v) {
    uint8_t t[10];
    int n = 0;
    do {
        t[n] = (uint8_t)(v & 0x7f);
        v >>= 7;
        if (v) t[n] |= 0x80;
        n++;
    } while (v);
    put(b, t, (size_t)n);
}

static void put_key(wbuf *b, uint32_t field, uint32_t wire) { put_varint(b, ((uint64_t)field << 3) | wire); }

static void put_bytes(wbuf *b, uint32_t field, const void *d, size_t n) {
    put_key(b, field, 2);
    put_varint(b, n);
    put(b, d, n);
}

typedef struct {
    const uint8_t *raw;
    size_t len;
    uint64_t off;
} weight;

typedef struct {
    weight *w;
    size_t n, cap;
    uint64_t blob;   // bytes so far
    int bad;
} weights;

/// A TensorProto with its raw_data moved to the weights.
static int tensor(pb_t msg, wbuf *out, weights *ws) {
    wbuf t = {0};
    pb_t r = msg;
    uint32_t f, w;
    int moved = 0;
    while (r.p < r.e) {
        const uint8_t *start = r.p;
        if (!pb_key(&r, &f, &w)) return 0;
        if (f == 9 && w == 2) {
            pb_t s;
            if (!pb_sub(&r, &s)) return 0;
            size_t len = (size_t)(s.e - s.p);
            if (ws->n == ws->cap) {
                ws->cap = ws->cap ? ws->cap * 2 : 256;
                weight *nw = realloc(ws->w, ws->cap * sizeof *nw);
                if (!nw) return 0;
                ws->w = nw;
            }
            ws->blob = (ws->blob + 63) & ~(uint64_t)63;
            ws->w[ws->n++] = (weight){s.p, len, ws->blob};
            put_key(&t, 1001, 0);
            put_varint(&t, ws->blob);
            put_key(&t, 1002, 0);
            put_varint(&t, len);
            ws->blob += len;
            moved = 1;
            continue;
        }
        if (!pb_skip(&r, w)) return 0;
        put(&t, start, (size_t)(r.p - start));
    }
    (void)moved;
    if (t.bad) return 0;
    put_bytes(out, 5, t.p, t.n);
    free(t.p);
    return 1;
}

/// A GraphProto with its initializers' data moved; everything else as it was.
static int graph(pb_t msg, wbuf *out, weights *ws) {
    wbuf g = {0};
    pb_t r = msg;
    uint32_t f, w;
    while (r.p < r.e) {
        const uint8_t *start = r.p;
        if (!pb_key(&r, &f, &w)) return 0;
        if (f == 5 && w == 2) {
            pb_t s;
            if (!pb_sub(&r, &s) || !tensor(s, &g, ws)) return 0;
            continue;
        }
        if (!pb_skip(&r, w)) return 0;
        put(&g, start, (size_t)(r.p - start));
    }
    if (g.bad) return 0;
    put_bytes(out, 7, g.p, g.n);
    free(g.p);
    return 1;
}

static int write_all(int fd, const void *p, size_t n) {
    const uint8_t *q = p;
    while (n) {
        ssize_t k = write(fd, q, n);
        if (k <= 0) return 0;
        q += k;
        n -= (size_t)k;
    }
    return 1;
}

int nn_prepare(const char *src, const char *dst, const uint8_t *sha256, char *err, size_t errlen) {
    int fd = open(src, O_RDONLY);
    struct stat st;
    if (fd < 0 || fstat(fd, &st) != 0 || st.st_size < 16) {
        if (fd >= 0) close(fd);
        snprintf(err, errlen, "cannot read %s", src);
        return -1;
    }
    size_t len = (size_t)st.st_size;
    uint8_t *map = mmap(NULL, len, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (map == MAP_FAILED) {
        snprintf(err, errlen, "cannot map %s", src);
        return -1;
    }
    int rc = -1;
    wbuf proto = {0};
    weights ws = {0};
    char tmp[4096];
    int out = -1;
    if (len >= 8 && !memcmp(map, NN_FNM_MAGIC, 8)) {
        snprintf(err, errlen, "%s is already prepared", src);
        goto done;
    }
    pb_t r = {map, map + len};
    uint32_t f, w;
    int has_graph = 0;
    while (r.p < r.e) {
        const uint8_t *start = r.p;
        if (!pb_key(&r, &f, &w)) goto bad;
        if (f == 7 && w == 2) {
            pb_t s;
            if (!pb_sub(&r, &s) || !graph(s, &proto, &ws)) goto bad;
            has_graph = 1;
            continue;
        }
        if (!pb_skip(&r, w)) goto bad;
        put(&proto, start, (size_t)(r.p - start));
    }
    if (!has_graph || proto.bad) goto bad;
    nn_fnm_header h;
    memset(&h, 0, sizeof h);
    memcpy(h.magic, NN_FNM_MAGIC, 8);
    h.version = 1;
    h.header_size = NN_FNM_HEADER;
    h.proto_off = NN_FNM_HEADER;
    h.proto_len = proto.n;
    h.blob_off = (h.proto_off + h.proto_len + NN_FNM_HEADER - 1) / NN_FNM_HEADER * NN_FNM_HEADER;
    h.blob_len = ws.blob;
    h.source_size = len;
    if (sha256) memcpy(h.source_sha256, sha256, 32);
    snprintf(tmp, sizeof tmp, "%s.part", dst);
    out = open(tmp, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (out < 0) {
        snprintf(err, errlen, "cannot write %s", tmp);
        goto done;
    }
    uint8_t *head = calloc(1, NN_FNM_HEADER);
    if (!head) goto bad;
    memcpy(head, &h, sizeof h);
    int ok = write_all(out, head, NN_FNM_HEADER) && write_all(out, proto.p, proto.n);
    free(head);
    static const uint8_t zeros[NN_FNM_HEADER];
    uint64_t pos = h.proto_off + h.proto_len;
    if (ok) ok = write_all(out, zeros, (size_t)(h.blob_off - pos));
    pos = h.blob_off;
    for (size_t i = 0; ok && i < ws.n; i++) {
        uint64_t at = h.blob_off + ws.w[i].off;
        ok = write_all(out, zeros, (size_t)(at - pos)) && write_all(out, ws.w[i].raw, ws.w[i].len);
        pos = at + ws.w[i].len;
    }
    if (ok) ok = fsync(out) == 0;
    if (close(out) != 0) ok = 0;
    out = -1;
    if (!ok || rename(tmp, dst) != 0) {
        unlink(tmp);
        snprintf(err, errlen, "cannot write %s", dst);
        goto done;
    }
    rc = 0;
    goto done;
bad:
    snprintf(err, errlen, "%s is not an ONNX model this runner can prepare", src);
done:
    if (out >= 0) {
        close(out);
        unlink(tmp);
    }
    free(proto.p);
    free(ws.w);
    munmap(map, len);
    return rc;
}
