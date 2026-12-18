// CNeural: the port of upstream Fasih 2.2's neural_host.c (Riad Assoum, PlanetBlindTech). Its request loop over
// stdin/stdout became fn_voice_speak, which gives the sound to a callback; ONNX Runtime became nn.h's runner. The
// block scheduling, the hold-back, WSOLA, the limiter, the gain and the trim are the same code, so the sound is the
// same sample for sample where the models' outputs are (see FasihNeuralTests). The resampler is new. The speed beyond
// the model's pace is changed by Sonic, as Fasih's own voices change theirs, unless the voice is set to upstream's WSOLA
// (fn_voice_use_upstream, for the comparison with upstream).
#include "fasih_neural.h"
#include "nn.h"
#include <fasih_sonic.h>

#define ACCELERATE_NEW_LAPACK 1
#include <Accelerate/Accelerate.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

// MARK: - resampler

struct fn_resampler {
    int32_t in_rate, out_rate;
    int64_t L, M;        // out/in = L/M, in lowest terms
    int T;               // taps per phase
    float *table;        // [L][T]
    float *buf;          // input, absolute index base .. base+n
    int64_t base, n, cap;
    int64_t total;       // input samples received
    int64_t k;           // next output
    int flushed;
};

static int64_t gcd64(int64_t a, int64_t b) {
    while (b) {
        int64_t t = a % b;
        a = b;
        b = t;
    }
    return a;
}

static double bessel_i0(double x) {
    double s = 1, t = 1;
    for (int k = 1; k < 64; k++) {
        t *= (x / (2 * k)) * (x / (2 * k));
        s += t;
        if (t < 1e-12 * s) break;
    }
    return s;
}

fn_resampler *fn_resampler_new(int32_t in_rate, int32_t out_rate) {
    if (in_rate <= 0 || out_rate <= 0) return NULL;
    fn_resampler *r = calloc(1, sizeof *r);
    if (!r) return NULL;
    int64_t g = gcd64(in_rate, out_rate);
    r->in_rate = in_rate;
    r->out_rate = out_rate;
    r->L = out_rate / g;
    r->M = in_rate / g;
    // the band of the lower rate, its top tenth the transition, 80 dB below it (Kaiser, beta 7.86)
    double half = 0.5 * (in_rate < out_rate ? in_rate : out_rate);
    double df = 0.1 * half, fc = half - df / 2, A = 80, beta = 0.1102 * (A - 8.7);
    int T = (int)ceil((A - 8) / (2.285 * 2 * M_PI) * in_rate / df);
    T += T & 1;
    r->T = T;
    r->table = malloc(sizeof(float) * (size_t)(r->L * T));
    if (!r->table) {
        free(r);
        return NULL;
    }
    double w = 2 * fc / in_rate, i0b = bessel_i0(beta);
    for (int64_t ph = 0; ph < r->L; ph++) {
        double sum = 0;
        float *row = r->table + ph * T;
        for (int j = 0; j < T; j++) {
            // output time t = n0 + ph/L; tap j reads input n0 - T/2 + 1 + j
            double d = (double)ph / (double)r->L + T / 2 - 1 - j;
            double u = d / (T / 2.0);
            double win = fabs(u) <= 1 ? bessel_i0(beta * sqrt(1 - u * u)) / i0b : 0;
            double x = w * d;
            double s = fabs(x) < 1e-12 ? 1 : sin(M_PI * x) / (M_PI * x);
            row[j] = (float)(w * s * win);
            sum += row[j];
        }
        for (int j = 0; j < T; j++) row[j] = (float)(row[j] / sum);
    }
    fn_resampler_reset(r);
    return r;
}

void fn_resampler_free(fn_resampler *r) {
    if (!r) return;
    free(r->table);
    free(r->buf);
    free(r);
}

static int rs_append(fn_resampler *r, const float *x, int64_t n) {
    if (r->n + n > r->cap) {
        int64_t cap = (r->n + n) * 2 + 4096;
        float *b = realloc(r->buf, sizeof(float) * (size_t)cap);
        if (!b) return 0;
        r->buf = b;
        r->cap = cap;
    }
    if (x) memcpy(r->buf + r->n, x, sizeof(float) * (size_t)n);
    else memset(r->buf + r->n, 0, sizeof(float) * (size_t)n);
    r->n += n;
    return 1;
}

void fn_resampler_reset(fn_resampler *r) {
    r->n = 0;
    r->base = -r->T;     // T samples of silence before the first
    r->total = 0;
    r->k = 0;
    r->flushed = 0;
    rs_append(r, NULL, r->T);
}

int64_t fn_resampler_max_out(const fn_resampler *r, int64_t n) {
    return (n + r->n + 2 * r->T + 2) * r->L / r->M + 2;
}

int64_t fn_resampler_run(fn_resampler *r, const float *in, int64_t n, float *out, int64_t cap, int flush) {
    if (n > 0) {
        if (!rs_append(r, in, n)) return 0;
        r->total += n;
    }
    if (flush && !r->flushed) {
        rs_append(r, NULL, r->T + 2);
        r->flushed = 1;
    }
    const int half = r->T / 2;
    int64_t made = 0;
    while (made < cap) {
        int64_t km = r->k * r->M;
        int64_t n0 = km / r->L, ph = km % r->L;
        if (r->flushed) {
            if (km >= r->total * r->L) break;          // past the end of the input
        } else if (n0 + half > r->total - 1) {
            break;                                     // needs input not here yet
        }
        int64_t first = n0 - half + 1 - r->base;
        float y;
        vDSP_dotpr(r->buf + first, 1, r->table + ph * r->T, 1, &y, (vDSP_Length)r->T);
        out[made++] = y;
        r->k++;
    }
    // drop the input no later output needs
    int64_t need = (r->k * r->M) / r->L - half + 1 - r->base;
    if (need > 8192) {
        memmove(r->buf, r->buf + need, sizeof(float) * (size_t)(r->n - need));
        r->n -= need;
        r->base += need;
    }
    return made;
}

// MARK: - the voice

typedef struct {
    double tempo;
    int N, Hs, D;
    float *win, *ola;
    float *in;
    int64_t in_len, in_cap, in_base;
    int64_t k, prev;
} Wsola;

#define LA_MAX 1024
typedef struct {
    int D, pos, fill;
    float ring[LA_MAX], req[LA_MAX];
    double g, att, rel;
    // the minimum of req[] kept by a monotonic queue: neural_host scans all D entries for every sample (441 at
    // 44.1 kHz); the queue gives the same minimum at a constant cost
    float qv[LA_MAX + 1];
    int64_t qi[LA_MAX + 1];
    int qh, qn;
    int64_t t;
} Limiter;

struct fn_voice {
    nn_model *am, *voc;
    int hop, sample_rate;
    int am_ids, voc_mel;        // input indexes
    Wsola ws;
    Limiter lim;
    double tempo_now;
    // Fasih: the speed changed by Sonic (upstream 0, the default) or by upstream's WSOLA (1)
    int upstream;
    fasih_sonic_stream sn;
    float *held;
    int64_t held_n, held_cap;
    int started;
    // the request in progress
    fn_audio_fn audio;
    void *ctx;
    int stop_req;
    fn_resampler *rs;
    int out_rate;
    float *tmp;
    int64_t tmp_cap;
    int16_t *pcm;
    int64_t pcm_cap;
    double t_start, first;
    int64_t sent;
    char err[256];
};

static double now_s(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + ts.tv_nsec * 1e-9;
}

static int grow(void **p, int64_t *cap, int64_t need, size_t es) {
    if (need <= *cap) return 1;
    int64_t c = need * 2 + 1024;
    void *q = realloc(*p, es * (size_t)c);
    if (!q) return 0;
    *p = q;
    *cap = c;
    return 1;
}

// MARK: WSOLA (2.2): 30 ms Hann frames at 50% overlap, each taken within +-8 ms of its place where it best continues
// the previous one

/// 0 when out of memory (2.23: every allocation is checked, as neural_host's are).
static int ws_start(Wsola *ws, double tempo, int rate) {
    ws->tempo = tempo;
    ws->N = (int)(rate * 0.030) & ~1;
    ws->Hs = ws->N / 2;
    ws->D = (int)(rate * 0.008);
    free(ws->win);
    free(ws->ola);
    ws->win = malloc(sizeof(float) * ws->N);
    ws->ola = calloc(ws->N, sizeof(float));
    if (!ws->win || !ws->ola) {
        free(ws->win);
        free(ws->ola);
        ws->win = ws->ola = NULL;
        return 0;
    }
    for (int i = 0; i < ws->N; i++) ws->win[i] = 0.5f - 0.5f * cosf(2.0f * 3.14159265f * i / ws->N);
    ws->in_len = 0;
    ws->in_base = 0;
    ws->k = 0;
    ws->prev = -1;
    return 1;
}

static int ws_push(Wsola *ws, const float *x, int64_t n) {
    if (ws->in_len + n > ws->in_cap) {
        int64_t cap = (ws->in_len + n) * 2 + 4096;
        float *q = realloc(ws->in, sizeof(float) * cap);
        if (!q) return 0;
        ws->in = q;
        ws->in_cap = cap;
    }
    memcpy(ws->in + ws->in_len, x, sizeof(float) * n);
    ws->in_len += n;
    return 1;
}

static float ws_at(const Wsola *ws, int64_t i) {
    i -= ws->in_base;
    return (i >= 0 && i < ws->in_len) ? ws->in[i] : 0.0f;
}

static int64_t ws_run(Wsola *ws, float *out, int64_t cap, int final) {
    int64_t made = 0;
    for (;;) {
        int64_t nominal = (int64_t)(ws->k * ws->Hs * ws->tempo);
        int64_t need = nominal + ws->D + ws->N;
        if (!final && need > ws->in_base + ws->in_len) break;
        if (final && nominal >= ws->in_base + ws->in_len) break;
        if (made + 2 * ws->Hs > cap) break;
        int64_t best = nominal;
        if (ws->prev >= 0) {
            int64_t nat = ws->prev + ws->Hs;
            double bc = -1e30;
            for (int64_t d = -ws->D; d <= ws->D; d += 2) {
                int64_t c = nominal + d;
                if (c < ws->in_base) continue;
                double acc = 0;
                for (int i = 0; i < ws->N; i += 2) acc += (double)ws_at(ws, nat + i) * ws_at(ws, c + i);
                if (acc > bc) {
                    bc = acc;
                    best = c;
                }
            }
        }
        for (int i = 0; i < ws->N; i++) ws->ola[i] += ws->win[i] * ws_at(ws, best + i);
        memcpy(out + made, ws->ola, sizeof(float) * ws->Hs);
        made += ws->Hs;
        memmove(ws->ola, ws->ola + ws->Hs, sizeof(float) * ws->Hs);
        memset(ws->ola + ws->Hs, 0, sizeof(float) * ws->Hs);
        ws->prev = best;
        ws->k++;
        int64_t keep = (int64_t)(ws->k * ws->Hs * ws->tempo) - ws->D - 2;
        if (ws->prev + ws->Hs < keep) keep = ws->prev + ws->Hs;
        if (keep > ws->in_base) {
            int64_t drop = keep - ws->in_base;
            if (drop > ws->in_len) drop = ws->in_len;
            memmove(ws->in, ws->in + drop, sizeof(float) * (ws->in_len - drop));
            ws->in_len -= drop;
            ws->in_base += drop;
        }
    }
    if (final && made + ws->Hs <= cap) {
        memcpy(out + made, ws->ola, sizeof(float) * ws->Hs);
        made += ws->Hs;
    }
    return made;
}

// MARK: the limiter (2.2): the gain lowered smoothly from 10 ms before a peak that would pass 97% of full scale,
// back over about 80 ms; the waveform is never cut

static void lim_start(Limiter *lim, int rate) {
    lim->D = (int)(rate * 0.010);
    if (lim->D > LA_MAX) lim->D = LA_MAX;
    if (lim->D < 8) lim->D = 8;
    lim->pos = 0;
    lim->fill = lim->D;
    lim->g = 1.0;
    for (int k = 0; k < LA_MAX; k++) {
        lim->ring[k] = 0.0f;
        lim->req[k] = 1.0f;
    }
    lim->att = 1.0 - exp(-4.0 / lim->D);
    lim->rel = 1.0 - exp(-1.0 / (rate * 0.08));
    lim->qh = lim->qn = 0;
    lim->t = 0;
}

/// One sample in (scaled, 1.0 = full scale), the sample from 10 ms earlier out, at a gain that is down in time for any
/// peak now in the look-ahead. neural_host returns it as int16 (y * 32767, truncated); this returns y.
static float lim_step(Limiter *lim, float in) {
    const float C = 0.97f;
    float delayed = lim->ring[lim->pos], a = fabsf(in);
    float r = a > C ? C / a : 1.0f;
    lim->ring[lim->pos] = in;
    lim->req[lim->pos] = r;
    lim->pos = (lim->pos + 1) % lim->D;
    // the window is the last D requests (the ring starts full of 1.0, which never lowers the minimum)
    const int Q = LA_MAX + 1;
    while (lim->qn && lim->qv[(lim->qh + lim->qn - 1) % Q] >= r) lim->qn--;
    lim->qv[(lim->qh + lim->qn) % Q] = r;
    lim->qi[(lim->qh + lim->qn) % Q] = lim->t;
    lim->qn++;
    while (lim->qi[lim->qh] <= lim->t - lim->D) {
        lim->qh = (lim->qh + 1) % Q;
        lim->qn--;
    }
    lim->t++;
    float target = lim->qv[lim->qh] < 1.0f ? lim->qv[lim->qh] : 1.0f;
    lim->g += (target - lim->g) * (target < lim->g ? lim->att : lim->rel);
    float y = delayed * (float)lim->g;
    if (y > C) y = C;
    else if (y < -C) y = -C;
    return y;
}

// MARK: output

/// Sound to the caller, resampled when asked.
static void send_now(fn_voice *v, const float *y, int64_t n, int flush) {
    if ((n <= 0 && !flush) || v->stop_req || !v->audio) return;
    const float *src = y;
    int64_t m = n;
    int round = 0;
    if (v->rs) {
        int64_t cap = fn_resampler_max_out(v->rs, n);
        if (!grow((void **)&v->tmp, &v->tmp_cap, cap, sizeof(float))) {
            v->stop_req = 1;
            return;
        }
        m = fn_resampler_run(v->rs, y, n, v->tmp, cap, flush);
        src = v->tmp;
        round = 1;
    }
    if (m <= 0) return;
    if (!grow((void **)&v->pcm, &v->pcm_cap, m, sizeof(int16_t))) {
        v->stop_req = 1;
        return;
    }
    for (int64_t i = 0; i < m; i++) {
        if (round) {
            float s = src[i] * 32767.0f;
            v->pcm[i] = (int16_t)(s > 32767.0f ? 32767 : s < -32768.0f ? -32768 : lrintf(s));
        } else {
            v->pcm[i] = (int16_t)(src[i] * 32767.0f);   // as neural_host's lim_step
        }
    }
    if (v->first < 0) v->first = now_s() - v->t_start;
    for (int64_t at = 0; at < m && !v->stop_req;) {
        int32_t c = (int32_t)(m - at > (1 << 30) ? (1 << 30) : m - at);
        if (v->audio(v->ctx, v->pcm + at, c) != 0) v->stop_req = 1;
        v->sent += c;
        at += c;
    }
}

static void out_pcm(fn_voice *v, const float *y, int64_t n) {
    if (v->started) {
        send_now(v, y, n, 0);
        return;
    }
    if (!grow((void **)&v->held, &v->held_cap, v->held_n + n, sizeof(float))) {
        v->stop_req = 1;
        return;
    }
    memcpy(v->held + v->held_n, y, sizeof(float) * n);
    v->held_n += n;
}

static void release_held(fn_voice *v) {
    v->started = 1;
    send_now(v, v->held, v->held_n, 0);
    v->held_n = 0;
}

static void emit(fn_voice *v, const float *w, int64_t len, float gain, int flush) {
    // gain: the driver's level for this voice; x 32000/32767 x 2 keeps the level it was measured at (Fasih's output
    // filter added 6 dB)
    const float k = gain * (32000.0f / 32767.0f) * 2.0f;
    int64_t total = (len > 0 ? len : 0) + (flush ? v->lim.D : 0);
    if (total <= 0) return;
    float *y = malloc(sizeof(float) * total);
    if (!y) {
        v->stop_req = 1;
        return;
    }
    int64_t m = 0;
    for (int64_t i = 0; i < len; i++) y[m++] = lim_step(&v->lim, w[i] * k);
    if (flush)
        for (int i = 0; i < v->lim.D; i++) y[m++] = lim_step(&v->lim, 0.0f);
    out_pcm(v, y, m);
    free(y);
}

// MARK: models

static void scalar_input(nn_tensor *t, int dtype, double value, void *buf) {
    memset(t, 0, sizeof *t);
    t->rank = 1;
    t->dims[0] = 1;
    t->count = 1;
    t->set = 1;
    t->data = buf;
    switch (dtype) {
    case NN_F64: t->dtype = NN_F64; *(double *)buf = value; break;
    case NN_I32: t->dtype = NN_I32; *(int32_t *)buf = (int32_t)value; break;
    case NN_I64: t->dtype = NN_I64; *(int64_t *)buf = (int64_t)value; break;
    default: t->dtype = NN_F32; *(float *)buf = (float)value; break;
    }
}

static int fail(fn_voice *v, const char *what, const char *why) {
    snprintf(v->err, sizeof v->err, "%s: %s", what, why);
    return -1;
}

/// The acoustic model: mel [1, 80, T] (released by the caller).
static int run_am(fn_voice *v, const int64_t *ids, int32_t n, const fn_params *p, nn_tensor *mel) {
    nn_model *m = v->am;
    nn_tensor in[16];
    double bufs[16];
    int64_t *ids32 = NULL;
    if (m->ninputs > 16) return fail(v, "acoustic model", "too many inputs");
    for (int k = 0; k < m->ninputs; k++) {
        const char *nm = m->names[m->inputs[k]];
        int dt = m->input_dtype[k];
        if (!strcmp(nm, "token_ids")) {
            nn_tensor *t = &in[k];
            memset(t, 0, sizeof *t);
            t->rank = 2;
            t->dims[0] = 1;
            t->dims[1] = n;
            t->count = n;
            t->set = 1;
            if (dt == NN_I32) {
                ids32 = malloc(sizeof(int32_t) * n);
                if (!ids32) return fail(v, "acoustic model", "out of memory");
                for (int32_t i = 0; i < n; i++) ((int32_t *)ids32)[i] = (int32_t)ids[i];
                t->dtype = NN_I32;
                t->data = ids32;
            } else {
                t->dtype = NN_I64;
                t->data = (void *)ids;
            }
        } else if (!strcmp(nm, "pace")) scalar_input(&in[k], dt, p->pace, &bufs[k]);
        else if (!strcmp(nm, "speaker")) scalar_input(&in[k], dt, p->speaker, &bufs[k]);
        else if (!strcmp(nm, "pitch_mul")) scalar_input(&in[k], dt, p->pitch_mul, &bufs[k]);
        else if (!strcmp(nm, "pitch_add")) scalar_input(&in[k], dt, p->pitch_add, &bufs[k]);
        else scalar_input(&in[k], dt, 0, &bufs[k]);     // any other one-value input (emotion...): 0
    }
    nn_tensor out[4];
    if (m->main.noutputs > 4) {
        free(ids32);
        return fail(v, "acoustic model", "too many outputs");
    }
    int rc = nn_run(m, in, out);
    free(ids32);
    if (rc != 0) return fail(v, "acoustic model", m->err);
    for (int k = 1; k < m->main.noutputs; k++) nn_release(&out[k]);
    if (out[0].dtype != NN_F32 || out[0].rank != 3 || out[0].dims[0] != 1 || out[0].dims[1] != 80) {
        nn_release(&out[0]);
        return fail(v, "acoustic model", "its output is not a mel spectrogram [1, 80, frames]");
    }
    *mel = out[0];
    return 0;
}

/// The vocoder on mel frames [s, e) of a [80, T] mel: wave (released by the caller).
static int run_voc(fn_voice *v, const float *mel, int64_t T, int64_t s, int64_t e, float denoise, nn_tensor *wave) {
    nn_model *m = v->voc;
    int64_t n = e - s;
    float *x = malloc(sizeof(float) * 80 * (n ? n : 1));
    if (!x) return fail(v, "vocoder", "out of memory");
    for (int c = 0; c < 80; c++) memcpy(x + c * n, mel + c * T + s, sizeof(float) * n);
    nn_tensor in[16];
    double bufs[16];
    if (m->ninputs > 16) {
        free(x);
        return fail(v, "vocoder", "too many inputs");
    }
    for (int k = 0; k < m->ninputs; k++) {
        const char *nm = m->names[m->inputs[k]];
        memset(&in[k], 0, sizeof in[k]);
        if (!strcmp(nm, "mel_spec") || !strcmp(nm, "input") || !strcmp(nm, "mel")) {
            in[k].dtype = NN_F32;
            in[k].rank = 3;
            in[k].dims[0] = 1;
            in[k].dims[1] = 80;
            in[k].dims[2] = n;
            in[k].count = 80 * n;
            in[k].data = x;
            in[k].set = 1;
        } else if (!strcmp(nm, "denoise") || !strcmp(nm, "strength")) {
            scalar_input(&in[k], m->input_dtype[k], denoise, &bufs[k]);
        }
    }
    nn_tensor out[4];
    if (m->main.noutputs > 4) {
        free(x);
        return fail(v, "vocoder", "too many outputs");
    }
    int rc = nn_run(m, in, out);
    free(x);
    if (rc != 0) return fail(v, "vocoder", m->err);
    for (int k = 1; k < m->main.noutputs; k++) nn_release(&out[k]);
    if (out[0].dtype != NN_F32) {
        nn_release(&out[0]);
        return fail(v, "vocoder", "its output is not float samples");
    }
    *wave = out[0];
    return 0;
}

// MARK: Fasih's speed: Sonic, as Fasih's own voices change theirs (RHVoice; the premium voices at its higher quality), in
// place of upstream's WSOLA: its fixed 30 ms slices, spliced where the sound matches best within 8 ms, are heard as a
// choppy voice at a screen reader's faster rates, while Sonic drops whole pitch periods, found in the sound itself.

/// 0 when out of memory.
static int sonic_start(fn_voice *v, double tempo, int rate) {
    if (v->sn) fasih_sonicDestroyStream(v->sn);
    v->sn = fasih_sonicCreateStream(rate, 1);
    if (!v->sn) return 0;
    fasih_sonicSetSpeed(v->sn, (float)tempo);
    fasih_sonicSetQuality(v->sn, 1);
    return 1;
}

/// Gives `n` samples to Sonic (and, at the end, what it still holds) and what comes out to emit(); 0 when out of memory.
static int sonic_emit(fn_voice *v, const float *w, int64_t n, float gain, int last) {
    for (int64_t i = 0; i < n;) {                         // Sonic takes an int count
        int k = (int)(n - i > (1 << 20) ? (1 << 20) : n - i);
        if (!fasih_sonicWriteFloatToStream(v->sn, (float *)(w + i), k)) return 0;
        i += k;
    }
    if (last && !fasih_sonicFlushStream(v->sn)) return 0;
    int avail = fasih_sonicSamplesAvailable(v->sn);
    float *o = malloc(sizeof(float) * (size_t)(avail > 0 ? avail : 1));
    if (!o) return 0;
    int made = avail > 0 ? fasih_sonicReadFloatFromStream(v->sn, o, avail) : 0;
    emit(v, o, made > 0 ? made : 0, gain, last);
    free(o);
    return 1;
}

/// neural_host's vocode(): runs the vocoder on mel frames [s, e) and gives samples [(a-s)*hop, (b-s)*hop).
static int vocode(fn_voice *v, const float *mel, int64_t T, int64_t s, int64_t e, int64_t a, int64_t b, float denoise,
                  float gain, int last) {
    nn_tensor wt;
    if (run_voc(v, mel, T, s, e, denoise, &wt) != 0) return 0;
    const float *w = wt.data;
    int64_t count = wt.count, hop = v->hop;
    int64_t from = (a - s) * hop, to = (b - s) * hop;
    if (to > count) to = count;
    if (last) {
        // the end: trailing silence after the last sound is cut, 40 ms kept (the " ." the driver adds for a clean
        // ending leaves some)
        int64_t keep = (int64_t)(0.04 * hop * 86.13);
        int64_t z = to;
        while (z > from && fabsf(w[z - 1]) < 0.004f) z--;
        if (z + keep < to) to = z + keep;
    }
    if (v->tempo_now == 1.0) {
        emit(v, w + from, to - from, gain, last);
    } else if (!v->upstream) {
        // Fasih: Sonic (see sonic_start)
        if (!sonic_emit(v, w + from, to - from, gain, last)) {
            nn_release(&wt);
            fail(v, "vocoder", "out of memory");
            return 0;
        }
    } else {
        if (to > from && !ws_push(&v->ws, w + from, to - from)) {
            nn_release(&wt);
            fail(v, "vocoder", "out of memory");
            return 0;
        }
        int64_t cap = (int64_t)((v->ws.in_len + v->ws.N * 2) / v->ws.tempo) + v->ws.N * 2;
        float *o = malloc(sizeof(float) * cap);
        if (!o) {
            nn_release(&wt);
            fail(v, "vocoder", "out of memory");
            return 0;
        }
        emit(v, o, ws_run(&v->ws, o, cap, last), gain, last);
        free(o);
    }
    nn_release(&wt);
    return 1;
}

// MARK: - API

fn_voice *fn_voice_open(const char *model, const char *vocoder, int32_t hop, int32_t sample_rate, char *err, size_t errlen) {
    fn_voice *v = calloc(1, sizeof *v);
    if (!v) {
        snprintf(err, errlen, "out of memory");
        return NULL;
    }
    char e[256];
    v->am = nn_load(model, e, sizeof e);
    if (!v->am) {
        snprintf(err, errlen, "acoustic model: %s", e);
        free(v);
        return NULL;
    }
    v->voc = nn_load(vocoder, e, sizeof e);
    if (!v->voc) {
        snprintf(err, errlen, "vocoder: %s", e);
        nn_free(v->am);
        free(v);
        return NULL;
    }
    int ids = 0, mel = 0;
    for (int k = 0; k < v->am->ninputs; k++) ids |= !strcmp(v->am->names[v->am->inputs[k]], "token_ids");
    for (int k = 0; k < v->voc->ninputs; k++) {
        const char *nm = v->voc->names[v->voc->inputs[k]];
        mel |= !strcmp(nm, "mel_spec") || !strcmp(nm, "input") || !strcmp(nm, "mel");
    }
    if (!ids || !mel || v->am->main.noutputs < 1 || v->voc->main.noutputs < 1) {
        snprintf(err, errlen, ids ? "the vocoder takes no mel spectrogram" : "the acoustic model takes no token_ids");
        fn_voice_close(v);
        return NULL;
    }
    v->hop = hop > 0 ? hop : 256;
    v->sample_rate = sample_rate > 0 ? sample_rate : (int)(v->hop * 86.13 + 0.5);
    v->tempo_now = 1.0;
    return v;
}

void fn_voice_close(fn_voice *v) {
    if (!v) return;
    nn_free(v->am);
    nn_free(v->voc);
    free(v->ws.win);
    free(v->ws.ola);
    free(v->ws.in);
    if (v->sn) fasih_sonicDestroyStream(v->sn);
    free(v->held);
    free(v->tmp);
    free(v->pcm);
    fn_resampler_free(v->rs);
    free(v);
}

int32_t fn_voice_sample_rate(const fn_voice *v) { return v->sample_rate; }
const char *fn_voice_error(const fn_voice *v) { return v->err; }

void fn_voice_weights(const fn_voice *v, uint64_t *mapped, uint64_t *copied) {
    if (mapped) *mapped = v->am->mapped_bytes + v->voc->mapped_bytes;
    if (copied) *copied = v->am->copied_bytes + v->voc->copied_bytes;
}

void fn_free(void *p) { free(p); }

int fn_voice_mel(fn_voice *v, const int64_t *ids, int32_t count, const fn_params *p, float **mel, int64_t *frames) {
    nn_tensor t;
    if (count <= 0) return fail(v, "acoustic model", "no ids");
    if (run_am(v, ids, count, p, &t) != 0) return -1;
    size_t bytes = sizeof(float) * (size_t)t.count;
    *mel = malloc(bytes ? bytes : 4);
    if (!*mel) {
        nn_release(&t);
        return fail(v, "acoustic model", "out of memory");
    }
    memcpy(*mel, t.data, bytes);
    *frames = t.dims[2];
    nn_release(&t);
    return 0;
}

int fn_voice_vocode(fn_voice *v, const float *mel, int64_t frames, float denoise, float **wave, int64_t *count) {
    nn_tensor t;
    if (run_voc(v, mel, frames, 0, frames, denoise, &t) != 0) return -1;
    size_t bytes = sizeof(float) * (size_t)t.count;
    *wave = malloc(bytes ? bytes : 4);
    if (!*wave) {
        nn_release(&t);
        return fail(v, "vocoder", "out of memory");
    }
    memcpy(*wave, t.data, bytes);
    *count = t.count;
    nn_release(&t);
    return 0;
}

int fn_voice_warm(fn_voice *v) {
    // the acoustic model on a short input, and the vocoder on a short silent mel (neural_host warms the vocoder at
    // the block sizes speech uses, which ONNX Runtime prepares per shape; here the point is reading the weights)
    static const int64_t ids[] = {4, 1};
    fn_params p = {1, 0, 1, 0, 0.025f, 1, 1, 0, 0};
    nn_tensor mel;
    if (run_am(v, ids, 2, &p, &mel) != 0) return -1;
    nn_release(&mel);
    enum { F = 64 };
    float *z = malloc(sizeof(float) * 80 * F);
    if (!z) return fail(v, "vocoder", "out of memory");
    for (int k = 0; k < 80 * F; k++) z[k] = -8.0f;
    nn_tensor w;
    int rc = run_voc(v, z, F, 0, F, 0.025f, &w);
    free(z);
    if (rc != 0) return -1;
    nn_release(&w);
    return 0;
}

static int stopped(fn_voice *v, fn_stop_fn stop) {
    if (!v->stop_req && stop && stop(v->ctx)) v->stop_req = 1;
    return v->stop_req;
}

int fn_voice_speak(fn_voice *v, const int64_t *ids, int32_t n, const fn_params *p, fn_audio_fn audio, fn_stop_fn stop,
                   void *ctx, fn_stats *stats) {
    double t0 = now_s();
    v->err[0] = 0;
    if (stats) memset(stats, 0, sizeof *stats);
    if (stats) stats->first_audio_seconds = -1;
    if (n <= 0 || n > 100000) return fail(v, "request", "no ids, or too many");
    // 2.23: a value that is not a number (NaN, infinity) is refused, as neural_host refuses it: a NaN gain was full-scale
    // noise
    if (!p || !isfinite(p->pace) || !isfinite(p->pitch_mul) || !isfinite(p->pitch_add) || !isfinite(p->denoise) ||
        !isfinite(p->gain) || !isfinite(p->tempo) || p->pace <= 0 || p->tempo <= 0 || p->gain < 0)
        return fail(v, "request", "a value that is not a number, or out of range");
    v->audio = audio;
    v->ctx = ctx;
    v->stop_req = 0;
    v->t_start = t0;
    v->first = -1;
    v->sent = 0;
    if (stopped(v, stop)) {
        v->audio = NULL;
        v->ctx = NULL;
        return 1;
    }
    nn_tensor melt;
    if (run_am(v, ids, n, p, &melt) != 0) return -1;
    double t_am = now_s() - t0;
    const float *mel = melt.data;
    int64_t T = melt.dims[2];
    v->tempo_now = (p->tempo > 1.01f && p->tempo < 4.0f) ? p->tempo : 1.0;
    lim_start(&v->lim, (int)(v->hop * 86.13 + 0.5));
    if (v->tempo_now != 1.0 && !(v->upstream ? ws_start(&v->ws, v->tempo_now, (int)(v->hop * 86.13 + 0.5))
                                              : sonic_start(v, v->tempo_now, (int)(v->hop * 86.13 + 0.5)))) {
        nn_release(&melt);
        return fail(v, "tempo", "out of memory");
    }
    int out_rate = p->out_rate > 0 && p->out_rate != v->sample_rate ? p->out_rate : 0;
    if (out_rate && (!v->rs || v->out_rate != out_rate)) {
        fn_resampler_free(v->rs);
        v->rs = fn_resampler_new(v->sample_rate, out_rate);
        v->out_rate = out_rate;
        if (!v->rs) {
            nn_release(&melt);
            return fail(v, "resampler", "out of memory");
        }
    }
    if (!out_rate && v->rs) {
        fn_resampler_free(v->rs);
        v->rs = NULL;
        v->out_rate = 0;
    }
    if (v->rs) fn_resampler_reset(v->rs);
    int ok = 1, stop_seen = 0;
    // blocks of 32, 64, 128, then 256 frames, with 32 frames of context on each side so the seams sound as one pass
    const int64_t CTX = 32;
    const double rate = v->hop * 86.13;
    int64_t a = 0, size = 32;
    double spent = 0;     // seconds the vocoder took so far
    int64_t made = 0;     // frames it made, context included
    v->started = 0;
    v->held_n = 0;
    while (ok && a < T) {
        if (stopped(v, stop)) {
            stop_seen = 1;
            break;
        }
        int64_t b = a + size;
        if (b + 24 >= T) b = T;   // no tiny last block
        int64_t s = a - CTX < 0 ? 0 : a - CTX, e = b + CTX > T ? T : b + CTX;
        double t1 = now_s();
        ok = vocode(v, mel, T, s, e, a, b, p->denoise, p->gain, b == T);
        if (p->slow > 1) {
            double extra = (now_s() - t1) * (p->slow - 1);
            struct timespec ts = {(time_t)extra, (long)((extra - (time_t)extra) * 1e9)};
            nanosleep(&ts, NULL);
        }
        spent += now_s() - t1;
        made += e - s;
        a = b;
        if (size < 256) size *= 2;
        if (!v->started && ok) {
            // the rest will take about spent/made per frame (its context included); the sound held back must last
            // longer than that, with a margin
            double per = spent / (double)made;
            int64_t left = T - a, blocks = (left + 255) / 256;
            double need = per * (left + 2 * CTX * blocks) * 1.3 + 0.02;
            double ready = v->held_n / rate;
            if (a >= T || ready >= need) release_held(v);
        }
    }
    if (ok && v->stop_req) stop_seen = 1;
    if (ok && !stop_seen && !v->started) release_held(v);
    if (ok && !stop_seen && v->rs) send_now(v, NULL, 0, 1);   // the resampler's last samples
    if (ok && v->stop_req) stop_seen = 1;
    nn_release(&melt);
    if (stats) {
        stats->acoustic_seconds = t_am;
        stats->vocoder_seconds = spent;
        stats->first_audio_seconds = v->first;
        stats->total_seconds = now_s() - t0;
        stats->frames = T;
        stats->samples = v->sent;
    }
    v->audio = NULL;
    v->ctx = NULL;
    if (!ok) return -1;
    return stop_seen ? 1 : 0;
}

int fn_prepare_model(const char *src, const char *dst, const uint8_t *sha256, char *err, size_t errlen) {
    return nn_prepare(src, dst, sha256, err, errlen);
}

int fn_model_check(const char *path, char *err, size_t errlen) {
    nn_model *m = nn_load(path, err, errlen);
    if (!m) return 0;
    nn_free(m);
    return 1;
}

int fn_prepared_info(const char *path, uint8_t sha256[32], uint64_t *source_size) {
    FILE *f = fopen(path, "rb");
    if (!f) return 0;
    nn_fnm_header h;
    int ok = fread(&h, sizeof h, 1, f) == 1 && !memcmp(h.magic, NN_FNM_MAGIC, 8) && h.version == 1;
    fclose(f);
    if (!ok) return 0;
    if (sha256) memcpy(sha256, h.source_sha256, 32);
    if (source_size) *source_size = h.source_size;
    return 1;
}

// MARK: - any model (tests)

fn_model *fn_model_open(const char *path, char *err, size_t errlen) { return nn_load(path, err, errlen); }
void fn_model_close(fn_model *m) { nn_free(m); }
int32_t fn_model_inputs(const fn_model *m) { return m->ninputs; }
int32_t fn_model_outputs(const fn_model *m) { return m->main.noutputs; }
const char *fn_model_input_name(const fn_model *m, int32_t i) { return m->names[m->inputs[i]]; }
const char *fn_model_output_name(const fn_model *m, int32_t i) { return m->names[m->main.outputs[i]]; }
const char *fn_model_error(const fn_model *m) { return m->err; }

int fn_model_run(fn_model *m, const fn_tensor *inputs, fn_tensor *outputs) {
    nn_tensor *in = calloc((size_t)m->ninputs + 1, sizeof *in);
    nn_tensor *out = calloc((size_t)m->main.noutputs + 1, sizeof *out);
    if (!in || !out) {
        free(in);
        free(out);
        snprintf(m->err, sizeof m->err, "out of memory");
        return -1;
    }
    for (int k = 0; k < m->ninputs; k++) {
        in[k].dtype = inputs[k].type;
        in[k].rank = inputs[k].rank;
        in[k].count = 1;
        for (int i = 0; i < inputs[k].rank && i < NN_MAXRANK; i++) {
            in[k].dims[i] = inputs[k].dims[i];
            in[k].count *= inputs[k].dims[i];
        }
        in[k].data = inputs[k].data;
        in[k].set = 1;
    }
    int rc = nn_run(m, in, out);
    for (int k = 0; k < m->main.noutputs; k++) {
        if (rc == 0) {
            size_t bytes = (size_t)out[k].count * nn_dtype_size(out[k].dtype);
            outputs[k].type = out[k].dtype;
            outputs[k].rank = out[k].rank;
            for (int i = 0; i < out[k].rank; i++) outputs[k].dims[i] = out[k].dims[i];
            outputs[k].data = malloc(bytes ? bytes : 1);
            if (outputs[k].data) memcpy(outputs[k].data, out[k].data, bytes);
        }
        nn_release(&out[k]);
    }
    free(in);
    free(out);
    return rc;
}

void fn_voice_use_upstream(fn_voice *v, int on) { v->upstream = on != 0; }
