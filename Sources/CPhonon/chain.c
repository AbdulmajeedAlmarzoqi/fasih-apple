// CPhonon: the port of upstream Fasih 2.23's phonon_host.c (Riad Assoum), its sound chain and the hold-back, the same
// code with its state in a struct (see include/fasih_phonon.h). Each function keeps upstream's name and body; what is
// written differently is marked. Floating point: no contraction (a*b+c fused), as upstream's builds have none (zig cc
// for x86-64), so the sound is the same sample for sample on every Mac and iPhone.
#pragma STDC FP_CONTRACT OFF
#include "fasih_phonon.h"
#include <fasih_sonic.h>

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#define RATE FP_RATE

/* ---- growable float buffer ---- */
typedef struct { float *d; int64_t n, cap; } Buf;

/* the Biquad of the tone filters */
typedef struct { double b0, b1, b2, a1, a2, z1, z2; int on; } Bq;

#define BLK 240                                     /* 10 ms */
#define LA 240

struct fp_chain {
    /* pitch */
    struct { double p, pos; Buf in; int64_t base; } rs;
    /* speed */
    struct {
        double tempo; int N, Hs, D; float *win, *ola;
        float *in; int64_t in_len, in_cap, in_base, k, prev;
        fasih_sonic_stream sn;                      /* Fasih: Sonic, unless upstream */
    } ws;
    /* Fasih: the chain as upstream's, sample for sample (1: its tests compare with upstream), or Fasih's (0, the
     * default): the speed changed by Sonic, not WSOLA, and the early stop only after a silence no pause inside a
     * sentence lasts (see fp_chain_frame) */
    int upstream;
    /* silence */
    struct { int started; Buf quiet, part; double max_pause; float thr; int64_t sent; } sg;
    /* tone */
    Bq eq[3];
    /* level */
    struct { int pos; float ring[LA], req[LA]; double g, att, rel; } lim;
    /* output, held back at the start */
    int16_t *held; int64_t held_n, held_cap;
    int started, failed;
    int16_t *pcm; int64_t pcm_cap;
    /* one request */
    struct {
        float gain; double tempo, t0, spent, worst, last_t, t_first; int64_t first_frames, frames_in, frames_est, quiet_raw, voiced_raw, voiced_frames, letters;
        int ended; Buf a, b, c;
    } rq;
    /* learned from the sentences already spoken: frames of speech for each letter (this voice's pace), and how long
     * this computer takes to make one frame */
    double learned_fpl, learned_per;
    /* 2.23: 'H': whether a sentence waits until it can no longer break (1, upstream's host until it is told) or starts
     * at once (0) */
    int hold_mode;
    /* 2.23: Fasih's timing log (upstream's FASIH_PROFILE_FILE): its lines go to this callback, when one is set */
    fp_log_fn log; void *log_ctx;
    fp_audio_fn audio; void *ctx;
    fp_clock_fn clock; void *clock_ctx;
};

/* Upstream's xmalloc/xrealloc exit the host when memory runs out; here the request stops (failed). */
static int buf_push(fp_chain *c, Buf *b, const float *x, int64_t n) {
    if (n <= 0) return 1;
    if (b->n + n > b->cap) {
        int64_t cap = (b->n + n) * 2 + 4096;
        float *d = realloc(b->d, sizeof(float) * cap);
        if (!d) { c->failed = 1; return 0; }
        b->d = d; b->cap = cap;
    }
    memcpy(b->d + b->n, x, sizeof(float) * n);
    b->n += n;
    return 1;
}

static double now_s(fp_chain *c) {
    if (c->clock) return c->clock(c->clock_ctx);
    struct timespec ts; clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec + ts.tv_nsec * 1e-9;
}

/* ---- pitch: cubic (Catmull-Rom) resampling by p; p > 1 raises the pitch and shortens the sound ---- */
static void rs_start(fp_chain *c, double p) { c->rs.p = p; c->rs.pos = 1.0; c->rs.in.n = 0; c->rs.base = 0; }
static float rs_at(fp_chain *c, int64_t i) { i -= c->rs.base; return (i >= 0 && i < c->rs.in.n) ? c->rs.in.d[i] : 0.0f; }
static void rs_run(fp_chain *c, const float *x, int64_t n, int final, Buf *out) {
    if (c->rs.p == 1.0) { buf_push(c, out, x, n); return; }
    if (!buf_push(c, &c->rs.in, x, n)) return;
    int64_t last = c->rs.base + c->rs.in.n;
    for (;;) {
        int64_t i = (int64_t)c->rs.pos;
        if (i + 2 >= last && !final) break;
        if (i >= last) break;
        double t = c->rs.pos - i;
        float y0 = rs_at(c, i - 1), y1 = rs_at(c, i), y2 = rs_at(c, i + 1), y3 = rs_at(c, i + 2);
        float a = -0.5f * y0 + 1.5f * y1 - 1.5f * y2 + 0.5f * y3, b = y0 - 2.5f * y1 + 2.0f * y2 - 0.5f * y3;
        float cc = -0.5f * y0 + 0.5f * y2, v = ((a * (float)t + b) * (float)t + cc) * (float)t + y1;
        if (!buf_push(c, out, &v, 1)) return;
        c->rs.pos += c->rs.p;
    }
    int64_t keep = (int64_t)c->rs.pos - 2;
    if (keep > c->rs.base) {
        int64_t drop = keep - c->rs.base; if (drop > c->rs.in.n) drop = c->rs.in.n;
        memmove(c->rs.in.d, c->rs.in.d + drop, sizeof(float) * (c->rs.in.n - drop));
        c->rs.in.n -= drop; c->rs.base += drop;
    }
}

/* ---- speed: Sonic (Fasih); upstream's WSOLA (as in neural_host; frames of 30 ms, 20 ms above 2.5x so a fast
 * syllable is not skipped) for the comparison with upstream ---- */
static int ws_start(fp_chain *c, double tempo) {
    c->ws.tempo = tempo;
    /* Fasih: Sonic, as Fasih's own voices change their speed (RHVoice; the premium voices at its higher quality), in
     * place of upstream's WSOLA: its fixed 20-30 ms slices, spliced where the sound matches best within 5-8 ms, are
     * heard as a choppy voice, more so as the speed goes up (VoiceOver's rates reach 3.7 and more), while Sonic drops or
     * repeats whole pitch periods, found in the sound itself. Near 1 the sound is left as it is, as upstream does. */
    if (!c->upstream) {
        if (c->ws.sn) { fasih_sonicDestroyStream(c->ws.sn); c->ws.sn = NULL; }
        if (tempo > 0.99 && tempo < 1.01) return 1;
        c->ws.sn = fasih_sonicCreateStream(RATE, 1);
        if (!c->ws.sn) { c->failed = 1; return 0; }
        fasih_sonicSetSpeed(c->ws.sn, (float)tempo);
        fasih_sonicSetQuality(c->ws.sn, 1);
        return 1;
    }
    c->ws.N = (int)(RATE * (tempo > 2.5 ? 0.020 : 0.030)) & ~1;
    c->ws.Hs = c->ws.N / 2; c->ws.D = (int)(RATE * (tempo > 2.5 ? 0.005 : 0.008));
    free(c->ws.win); free(c->ws.ola);
    c->ws.win = malloc(sizeof(float) * c->ws.N);
    c->ws.ola = calloc(c->ws.N, sizeof(float));
    if (!c->ws.win || !c->ws.ola) { c->failed = 1; return 0; }
    for (int i = 0; i < c->ws.N; i++) c->ws.win[i] = 0.5f - 0.5f * cosf(2.0f * 3.14159265f * i / c->ws.N);
    c->ws.in_len = 0; c->ws.in_base = 0; c->ws.k = 0; c->ws.prev = -1;
    return 1;
}
static float ws_at(fp_chain *c, int64_t i) { i -= c->ws.in_base; return (i >= 0 && i < c->ws.in_len) ? c->ws.in[i] : 0.0f; }
static void ws_run(fp_chain *c, const float *x, int64_t n, int final, Buf *out) {
    if (c->ws.tempo > 0.99 && c->ws.tempo < 1.01) { buf_push(c, out, x, n); return; }
    if (!c->upstream) {
        if (!c->ws.sn) { c->failed = 1; return; }
        for (int64_t i = 0; i < n; ) {                  /* Sonic takes an int count */
            int k = (int)(n - i > 1 << 20 ? 1 << 20 : n - i);
            if (!fasih_sonicWriteFloatToStream(c->ws.sn, (float *)(x + i), k)) { c->failed = 1; return; }
            i += k;
        }
        if (final && !fasih_sonicFlushStream(c->ws.sn)) { c->failed = 1; return; }
        int avail;
        while ((avail = fasih_sonicSamplesAvailable(c->ws.sn)) > 0) {
            if (out->n + avail > out->cap) {
                int64_t cap = (out->n + avail) * 2 + 4096;
                float *d = realloc(out->d, sizeof(float) * cap);
                if (!d) { c->failed = 1; return; }
                out->d = d; out->cap = cap;
            }
            int got = fasih_sonicReadFloatFromStream(c->ws.sn, out->d + out->n, avail);
            if (got <= 0) break;
            out->n += got;
        }
        return;
    }
    if (c->ws.in_len + n > c->ws.in_cap) {
        int64_t cap = (c->ws.in_len + n) * 2 + 4096;
        float *d = realloc(c->ws.in, sizeof(float) * cap);
        if (!d) { c->failed = 1; return; }
        c->ws.in = d; c->ws.in_cap = cap;
    }
    if (n > 0) { memcpy(c->ws.in + c->ws.in_len, x, sizeof(float) * n); c->ws.in_len += n; }
    for (;;) {
        int64_t nominal = (int64_t)(c->ws.k * c->ws.Hs * c->ws.tempo);
        if (!final && nominal + c->ws.D + c->ws.N > c->ws.in_base + c->ws.in_len) break;
        if (final && nominal >= c->ws.in_base + c->ws.in_len) break;
        int64_t best = nominal;
        if (c->ws.prev >= 0) {
            int64_t nat = c->ws.prev + c->ws.Hs; double bc = -1e30;
            for (int64_t d = -c->ws.D; d <= c->ws.D; d += 2) {
                int64_t cand = nominal + d; if (cand < c->ws.in_base) continue;
                double acc = 0;
                for (int i = 0; i < c->ws.N; i += 2) acc += (double)ws_at(c, nat + i) * ws_at(c, cand + i);
                if (acc > bc) { bc = acc; best = cand; }
            }
        }
        for (int i = 0; i < c->ws.N; i++) c->ws.ola[i] += c->ws.win[i] * ws_at(c, best + i);
        if (!buf_push(c, out, c->ws.ola, c->ws.Hs)) return;
        memmove(c->ws.ola, c->ws.ola + c->ws.Hs, sizeof(float) * c->ws.Hs);
        memset(c->ws.ola + c->ws.Hs, 0, sizeof(float) * c->ws.Hs);
        c->ws.prev = best; c->ws.k++;
        int64_t keep = (int64_t)(c->ws.k * c->ws.Hs * c->ws.tempo) - c->ws.D - 2;
        if (c->ws.prev + c->ws.Hs < keep) keep = c->ws.prev + c->ws.Hs;
        if (keep > c->ws.in_base) {
            int64_t drop = keep - c->ws.in_base; if (drop > c->ws.in_len) drop = c->ws.in_len;
            memmove(c->ws.in, c->ws.in + drop, sizeof(float) * (c->ws.in_len - drop));
            c->ws.in_len -= drop; c->ws.in_base += drop;
        }
    }
    if (final) buf_push(c, out, c->ws.ola, c->ws.Hs);
}

/* ---- silence: none before speech, none after it, and no pause inside longer than max_pause ---- */
static void sg_start(fp_chain *c, double max_pause) {
    c->sg.started = 0; c->sg.quiet.n = 0; c->sg.part.n = 0; c->sg.max_pause = max_pause; c->sg.thr = 0.006f;   /* about -44 dBFS */
    c->sg.sent = 0;
}
static void sg_block(fp_chain *c, const float *b, Buf *out) {
    double e = 0; for (int i = 0; i < BLK; i++) e += (double)b[i] * b[i];
    int loud = sqrt(e / BLK) > c->sg.thr;
    if (!c->sg.started) {
        if (!loud) { c->sg.quiet.n = 0; buf_push(c, &c->sg.quiet, b, BLK); return; }   /* keeps the 10 ms before the onset */
        c->sg.started = 1;
        buf_push(c, out, c->sg.quiet.d, c->sg.quiet.n); c->sg.quiet.n = 0;
        buf_push(c, out, b, BLK); return;
    }
    int64_t cap = (int64_t)(c->sg.max_pause * RATE), fade = RATE / 25;
    if (!loud) {
        /* the first 40 ms after a word (where it fades) go out at once: a pause or the end of the sentence, they are
         * heard either way, and the end no longer waits for the model to finish */
        if (!buf_push(c, &c->sg.quiet, b, BLK)) return;
        int64_t lim2 = fade < cap / 2 ? fade : cap / 2;
        if (c->sg.sent < lim2) {
            int64_t k = c->sg.quiet.n < lim2 ? c->sg.quiet.n : lim2;
            buf_push(c, out, c->sg.quiet.d + c->sg.sent, k - c->sg.sent);
            c->sg.sent = k;
        }
        return;
    }
    if (c->sg.quiet.n > cap) {
        /* a long pause: its start and its end are kept (where the sound fades and comes back), its middle goes */
        int64_t h = cap / 2;
        if (h > c->sg.sent) buf_push(c, out, c->sg.quiet.d + c->sg.sent, h - c->sg.sent);
        buf_push(c, out, c->sg.quiet.d + c->sg.quiet.n - (cap - h), cap - h);
    } else buf_push(c, out, c->sg.quiet.d + c->sg.sent, c->sg.quiet.n - c->sg.sent);
    c->sg.quiet.n = 0; c->sg.sent = 0;
    buf_push(c, out, b, BLK);
}
static void sg_run(fp_chain *c, const float *x, int64_t n, int final, Buf *out) {
    if (!buf_push(c, &c->sg.part, x, n)) return;
    int64_t k = 0;
    for (; k + BLK <= c->sg.part.n; k += BLK) sg_block(c, c->sg.part.d + k, out);
    if (k > 0) { memmove(c->sg.part.d, c->sg.part.d + k, sizeof(float) * (c->sg.part.n - k)); c->sg.part.n -= k; }
    if (final && c->sg.started) {
        /* after the last word: its fading has gone out already; the rest of the trailing silence goes */
        c->sg.quiet.n = 0; c->sg.sent = 0;
    }
}

/* ---- tone: RBJ biquads ---- */
static void bq_set(Bq *f, int kind, double fc, double db, double q) {
    f->z1 = f->z2 = 0; f->on = fabs(db) > 0.05;
    if (!f->on) return;
    double A = pow(10.0, db / 40.0), w = 2 * 3.14159265358979 * fc / RATE, cw = cos(w), sw = sin(w);
    double b0, b1, b2, a0, a1, a2;
    if (kind == 1) {                                /* peak */
        double al = sw / (2 * q);
        b0 = 1 + al * A; b1 = -2 * cw; b2 = 1 - al * A; a0 = 1 + al / A; a1 = -2 * cw; a2 = 1 - al / A;
    } else {                                        /* shelves, slope 1 */
        double al = sw / 2 * sqrt(2.0), sA = 2 * sqrt(A) * al;
        if (kind == 0) {
            b0 = A * ((A + 1) - (A - 1) * cw + sA); b1 = 2 * A * ((A - 1) - (A + 1) * cw); b2 = A * ((A + 1) - (A - 1) * cw - sA);
            a0 = (A + 1) + (A - 1) * cw + sA; a1 = -2 * ((A - 1) + (A + 1) * cw); a2 = (A + 1) + (A - 1) * cw - sA;
        } else {
            b0 = A * ((A + 1) + (A - 1) * cw + sA); b1 = -2 * A * ((A - 1) + (A + 1) * cw); b2 = A * ((A + 1) + (A - 1) * cw - sA);
            a0 = (A + 1) - (A - 1) * cw + sA; a1 = 2 * ((A - 1) - (A + 1) * cw); a2 = (A + 1) - (A - 1) * cw - sA;
        }
    }
    f->b0 = b0 / a0; f->b1 = b1 / a0; f->b2 = b2 / a0; f->a1 = a1 / a0; f->a2 = a2 / a0;
}
static float bq_step(Bq *f, float x) {
    if (!f->on) return x;
    double y = f->b0 * x + f->z1;
    f->z1 = f->b1 * x - f->a1 * y + f->z2;
    f->z2 = f->b2 * x - f->a2 * y;
    return (float)y;
}

/* ---- level: look-ahead limiter (neural_host's) ---- */
static void lim_start(fp_chain *c) {
    c->lim.pos = 0; c->lim.g = 1.0;
    for (int k = 0; k < LA; k++) { c->lim.ring[k] = 0.0f; c->lim.req[k] = 1.0f; }
    c->lim.att = 1.0 - exp(-4.0 / LA); c->lim.rel = 1.0 - exp(-1.0 / (RATE * 0.08));
}
static int16_t lim_step(fp_chain *c, float in) {
    const float C = 0.97f;
    float delayed = c->lim.ring[c->lim.pos], a = fabsf(in);
    c->lim.ring[c->lim.pos] = in; c->lim.req[c->lim.pos] = a > C ? C / a : 1.0f;
    c->lim.pos = (c->lim.pos + 1) % LA;
    float target = 1.0f;
    for (int k = 0; k < LA; k++) if (c->lim.req[k] < target) target = c->lim.req[k];
    c->lim.g += (target - c->lim.g) * (target < c->lim.g ? c->lim.att : c->lim.rel);
    float y = delayed * (float)c->lim.g;
    if (y > C) y = C; else if (y < -C) y = -C;
    return (int16_t)lrintf(y * 32767.0f);
}

/* ---- output, held back at the start until it cannot run dry ---- */
static void send_now(fp_chain *c, const int16_t *p, int64_t n) {
    if (n <= 0 || c->failed) return;
    if (c->audio && c->audio(c->ctx, p, n) != 0) c->failed = 1;
}
static void out_pcm(fp_chain *c, const int16_t *p, int64_t n) {
    if (c->started) { send_now(c, p, n); return; }
    if (c->held_n + n > c->held_cap) {
        int64_t cap = (c->held_n + n) * 2;
        int16_t *h = realloc(c->held, sizeof(int16_t) * cap);
        if (!h) { c->failed = 1; return; }
        c->held = h; c->held_cap = cap;
    }
    memcpy(c->held + c->held_n, p, sizeof(int16_t) * n); c->held_n += n;
}
static void release_held(fp_chain *c) { c->started = 1; send_now(c, c->held, c->held_n); c->held_n = 0; }

static void chain(fp_chain *c, const float *x, int64_t n, int final) {
    c->rq.a.n = c->rq.b.n = c->rq.c.n = 0;
    rs_run(c, x, n, final, &c->rq.a);
    ws_run(c, c->rq.a.d, c->rq.a.n, final, &c->rq.b);
    sg_run(c, c->rq.b.d, c->rq.b.n, final, &c->rq.c);
    if (c->failed) return;
    if (c->rq.c.n == 0 && !final) return;
    int64_t tail = final ? LA : 0;
    /* upstream allocates this buffer for every call; here it is kept */
    if (c->rq.c.n + tail > c->pcm_cap) {
        int64_t cap = (c->rq.c.n + tail) * 2 + 4096;
        int16_t *p = realloc(c->pcm, sizeof(int16_t) * cap);
        if (!p) { c->failed = 1; return; }
        c->pcm = p; c->pcm_cap = cap;
    }
    int16_t *pcm = c->pcm;
    int64_t m = 0;
    const float k = c->rq.gain;
    for (int64_t i = 0; i < c->rq.c.n; i++) {
        float v = c->rq.c.d[i];
        for (int f = 0; f < 3; f++) v = bq_step(&c->eq[f], v);
        pcm[m++] = lim_step(c, v * k);
    }
    for (int64_t i = 0; i < tail; i++) pcm[m++] = lim_step(c, 0.0f);
    out_pcm(c, pcm, m);
}

/* upstream's on_frame, after its check for a stop sent by the driver (the caller asks before giving the frame) */
int fp_chain_frame(fp_chain *c, const float *pcm, size_t n) {
    if (c->failed) return 0;
    double t = now_s(c);
    int64_t frames = (int64_t)(n / 1920 ? n / 1920 : 1);
    double step = (t - c->rq.last_t) / (double)frames;        /* what each of these frames took */
    c->rq.last_t = t;
    c->rq.spent = t - c->rq.t0;
    if (c->rq.frames_in == 0) { c->rq.t_first = t; c->rq.first_frames = frames; }   /* the first frames carry the start-up */
    c->rq.frames_in += frames;
    if (c->rq.frames_in > 1 && step > c->rq.worst) c->rq.worst = step;
    chain(c, pcm, (int64_t)n, 0);
    /* the model's closing silence: after the last word it goes on making up to most of a second of silence, which is
     * cut anyway; once there has been more silence than any pause inside a sentence, it is stopped there, so the next
     * sentence does not wait for it */
    {
        double e = 0; for (size_t i = 0; i < n; i++) e += (double)pcm[i] * pcm[i];
        if (n && sqrt(e / n) > c->sg.thr) { c->rq.voiced_raw += (int64_t)n; c->rq.quiet_raw = 0; c->rq.voiced_frames = c->rq.frames_in; }
        else if (c->rq.voiced_raw) c->rq.quiet_raw += (int64_t)n;
        /* Fasih: upstream stops at 0.4 s, but Phonon pauses 0.5-0.7 s at a comma, and the model itself ends about a
         * quarter of a second after the last word: so 0.4 s cut sentences at a comma once 70% of the frames expected
         * were made (WhatsApp's "message, time, Delivered" lost its last words), and the frames per letter learned from
         * the cut sentence made it cut sooner. Here it stops only a model that goes on making silence, after longer
         * than any pause inside a sentence (the silence costs a few frames, and is not heard: the gate trims it). */
        double stop_after = c->upstream ? 0.40 : 1.50;
        if (c->rq.voiced_raw && c->rq.quiet_raw >= (int64_t)(stop_after * RATE) && c->rq.frames_in >= c->rq.frames_est * 7 / 10) {
            c->rq.ended = 1;
            return 0;
        }
    }
    if (!c->started && c->sg.started) {
        /* what is left will take about this long a frame (the average, or the slowest frame so far if that is slower:
         * the start is the slowest part, and a computer busy with something else slows down); the sound held back must
         * outlast it, with a margin */
        /* 2.23: the pace of the frames after the first ones (which carry the model's start-up), blended with what was
         * learned on the sentences before. The slowest single frame no longer decides: one hiccup (another program
         * busy for a tenth of a second) made a long sentence wait seconds although it was made twice as fast as it
         * is spoken; the margin below covers such hiccups. */
        double per = c->rq.spent / (double)c->rq.frames_in;
        if (c->rq.frames_in - c->rq.first_frames >= 3) per = (t - c->rq.t_first) / (double)(c->rq.frames_in - c->rq.first_frames);
        if (c->learned_per > 0) per = c->rq.frames_in - c->rq.first_frames >= 8 ? 0.7 * per + 0.3 * c->learned_per : 0.5 * (per + c->learned_per);
        double out_per = 0.080 / c->rq.tempo;                 /* seconds of sound one frame gives, after the speed */
        /* a short text whose sound has stopped for a tenth of a second is said: nothing is left to wait for */
        int word_done = c->rq.frames_est * out_per < 0.35 && c->rq.voiced_raw > 0 && c->rq.quiet_raw >= (int64_t)(0.10 * RATE);
        /* 2.23: less where pauses are shortened: what the frames so far gave (once the speech has started) */
        if (c->rq.frames_in - c->rq.first_frames >= 3) {
            double got = (double)c->held_n / RATE / (double)c->rq.frames_in;
            if (got < out_per) out_per = 0.5 * (got + out_per);
        }
        int64_t left = c->rq.frames_est - c->rq.frames_in; if (left < 0) left = 0;
        double need = per > 0.85 * out_per ? (per - 0.85 * out_per) * left * 1.3 + 0.15 : 0.0;
        /* a word or two (under about a third of a second of sound) is held back whole when the computer is slower than
         * the speech: waiting for its last syllable costs less than a break inside it */
        if (per > out_per && c->rq.frames_est * out_per < 0.35) {   /* 2.23: only when it truly cannot keep up */
            need = c->rq.frames_est * out_per;
            /* the word is over once its sound has stopped after enough of it: then it goes at once, not after the
             * model's closing silence (which took a short word another quarter of a second or more) */
            if (word_done) need = 0;
        }
        /* a computer near the speech's own pace is measured on a few more frames before the sound starts: the first
         * ones say too little, and a guess too low there breaks the speech a few seconds in */
        int sure = word_done || c->rq.frames_in - c->rq.first_frames >= 8 || per < 0.7 * out_per || c->rq.frames_in >= c->rq.frames_est;
        if (!c->hold_mode) { need = 0; sure = 1; }      /* at once: the first sound goes as soon as it is made */
        if (sure && (double)c->held_n / RATE >= need) {
            /* upstream writes the line to its timing log; here it goes to the log callback (Fasih's diagnostics) */
            if (c->log) {
                char line[256];
                snprintf(line, sizeof line, "phonon: sound starts %.0f ms into the sentence, %lld of about %lld frames made, %.1f ms a frame (%.1f ms of sound each), %.0f ms held back",
                         1000 * (now_s(c) - c->rq.t0), (long long)c->rq.frames_in, (long long)c->rq.frames_est, 1000 * per, 1000 * out_per, 1000.0 * c->held_n / RATE);
                c->log(c->log_ctx, line);
            }
            release_held(c);
        }
    }
    return !c->failed;
}

/* letters of text, its marks (harakat, Quranic signs, combining accents), spaces and punctuation not counted */
int64_t fp_letters(const char *t) {
    int64_t k = 0;
    const unsigned char *s = (const unsigned char *)t;
    while (*s) {
        uint32_t c; int len;
        if (*s < 0x80) { c = *s; len = 1; }
        else if ((*s & 0xE0) == 0xC0) { c = *s & 0x1F; len = 2; }
        else if ((*s & 0xF0) == 0xE0) { c = *s & 0x0F; len = 3; }
        else { c = *s & 0x07; len = 4; }
        for (int i = 1; i < len; i++) { if ((s[i] & 0xC0) != 0x80) { len = i; break; } c = (c << 6) | (s[i] & 0x3F); }
        s += len;
        int mark = (c >= 0x0300 && c <= 0x036F) || (c >= 0x0610 && c <= 0x061A) || (c >= 0x064B && c <= 0x065F) ||
                   c == 0x0670 || (c >= 0x06D6 && c <= 0x06ED);
        int sep = c < 0x80 ? !((c >= '0' && c <= '9') || ((c | 32) >= 'a' && (c | 32) <= 'z')) : (c == 0x060C || c == 0x061B || c == 0x061F);
        if (!mark && !sep) k++;
    }
    return k;
}

/* upstream's speak(), up to the model's call */
int fp_chain_begin(fp_chain *c, const fp_params *p, const char *text, fp_audio_fn audio, void *ctx) {
    float tempo = p->tempo, pitch = p->pitch, gain = p->gain, el = p->eq_low_db, em = p->eq_mid_db, eh = p->eq_high_db,
          maxp = p->max_pause;
    c->audio = audio; c->ctx = ctx;
    c->started = 0; c->held_n = 0; c->failed = 0; c->rq.ended = 0;
    if (!isfinite(tempo) || !isfinite(pitch) || !isfinite(gain) || !isfinite(el) || !isfinite(em) || !isfinite(eh) ||
        !isfinite(maxp) || tempo < 0.25f || tempo > 8.0f || pitch < 0.5f || pitch > 2.0f || gain < 0 || gain > 16.0f) {
        c->audio = NULL; c->ctx = NULL;
        return -1;
    }
    #define CLAMP(v, a, b) ((v) < (a) ? (a) : (v) > (b) ? (b) : (v))
    rs_start(c, pitch);
    /* resampling by p shortens the sound by p: the time-scaling makes up the rest of the speed */
    if (!ws_start(c, tempo / pitch)) return -1;     /* memory ran out (upstream's host exits) */
    sg_start(c, maxp > 0.02f ? maxp : 0.02f);
    bq_set(&c->eq[0], 0, 250.0, CLAMP(el, -9.0f, 9.0f), 0.7);
    bq_set(&c->eq[1], 1, 2500.0, CLAMP(em, -9.0f, 9.0f), 0.9);
    bq_set(&c->eq[2], 2, 6000.0, CLAMP(eh, -9.0f, 9.0f), 0.7);
    lim_start(c);
    c->rq.gain = gain; c->rq.tempo = tempo; c->rq.t0 = now_s(c); c->rq.spent = 0; c->rq.frames_in = 0;
    /* the frames still to come that hold speech: about 0.6 a letter (measured), so 0.7 a letter and 2 more; harakat,
     * spaces and punctuation are not counted (the model's closing silence is made too, but nothing waits for it) */
    c->rq.letters = fp_letters(text ? text : "");
    c->rq.frames_est = (int64_t)((c->learned_fpl > 0 ? c->learned_fpl * 1.15 : 0.9) * c->rq.letters + 3);
    c->rq.voiced_frames = 0;
    c->rq.worst = 0; c->rq.last_t = c->rq.t0; c->rq.quiet_raw = c->rq.voiced_raw = 0; c->rq.ended = 0;
    return 0;
}

int fp_chain_ended(const fp_chain *c) { return c->rq.ended; }
int fp_chain_failed(const fp_chain *c) { return c->failed; }
int64_t fp_chain_frames(const fp_chain *c) { return c->rq.frames_in; }
int fp_chain_heard(const fp_chain *c) { return c->rq.voiced_raw > 0; }

/* upstream's speak(), after the model returned with the sentence done */
void fp_chain_finish(fp_chain *c) {
    chain(c, NULL, 0, 1);
    if (!c->started) release_held(c);
    if (c->rq.letters >= 4 && c->rq.voiced_frames > 0) {
        double fpl = (double)c->rq.voiced_frames / (double)c->rq.letters;
        c->learned_fpl = c->learned_fpl > 0 ? 0.7 * c->learned_fpl + 0.3 * fpl : fpl;
        /* the steady cost of a frame (start-up left out); it follows a slower computer faster than a quicker one */
        if (c->rq.frames_in - c->rq.first_frames >= 3) {
            double per = (c->rq.last_t - c->rq.t_first) / (double)(c->rq.frames_in - c->rq.first_frames);
            c->learned_per = c->learned_per <= 0 ? per : per > c->learned_per ? 0.5 * c->learned_per + 0.5 * per : 0.8 * c->learned_per + 0.2 * per;
        }
    }
    if (c->log) {
        char line[160];
        snprintf(line, sizeof line, "phonon: %lld letters, %lld frames made in %.0f ms (%.1fx as fast as spoken)", (long long)c->rq.letters,
                 (long long)c->rq.frames_in, 1000 * c->rq.spent, c->rq.spent > 0 ? c->rq.frames_in * 0.080 / c->rq.spent : 0.0);
        c->log(c->log_ctx, line);
    }
    c->audio = NULL; c->ctx = NULL;
}

void fp_chain_abort(fp_chain *c) {
    c->held_n = 0;
    c->audio = NULL; c->ctx = NULL;
}

fp_chain *fp_chain_new(void) {
    fp_chain *c = calloc(1, sizeof *c);
    if (c) c->hold_mode = 1;                        /* upstream's host waits until it is told otherwise */
    return c;
}

void fp_chain_free(fp_chain *c) {
    if (!c) return;
    free(c->rs.in.d); free(c->ws.win); free(c->ws.ola); free(c->ws.in);
    if (c->ws.sn) fasih_sonicDestroyStream(c->ws.sn);
    free(c->sg.quiet.d); free(c->sg.part.d); free(c->held); free(c->pcm);
    free(c->rq.a.d); free(c->rq.b.d); free(c->rq.c.d);
    free(c);
}

void fp_chain_set_clock(fp_chain *c, fp_clock_fn clock, void *ctx) { c->clock = clock; c->clock_ctx = ctx; }

void fp_chain_forget(fp_chain *c) { c->learned_fpl = 0.0; c->learned_per = 0.0; }

void fp_chain_use_upstream(fp_chain *c, int on) { c->upstream = on != 0; }

/* upstream's 'H' */
void fp_chain_set_hold(fp_chain *c, int hold) { c->hold_mode = hold ? 1 : 0; }
int fp_chain_hold(const fp_chain *c) { return c->hold_mode; }

void fp_chain_set_log(fp_chain *c, fp_log_fn log, void *ctx) { c->log = log; c->log_ctx = ctx; }
