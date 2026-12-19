/* chain_reference: upstream Fasih 2.23's phonon_host.c, its own code, run on given frames instead of a model: the
 * reference CPhonon is compared with, sample for sample and block for block (Tests/FasihPhononTests/ChainTests.swift).
 *
 * usage: chain_reference REQUESTS OUT [PROFILE]
 *   build: clang -O2 -ffp-contract=off -I $FASIH_REPO/addon_src/phonon_host Tools/phonon/chain_reference.c \
 *          $FASIH_REPO/addon_src/sonic/sonic.c -o chain_reference
 *   (upstream 2.23's phonon_host.c, from 46b2691 on, changes the speed with its copy of Sonic, addon_src/sonic)
 *
 * upstream's file is included whole; only what lies outside it is stood in for: the model (p_speak gives each request's
 * frames to upstream's on_frame, in order, and stops when it returns false), the driver (each request is written into
 * the pipe upstream's host reads from, and a stop 'C' before the frame a request says; its hold mode, as the driver's
 * 'H' sets it), and the clock (it moves by a fixed step at every reading, so the hold-back decides the same way every
 * run; the first frame of a request may take a step of its own, the model's start-up).
 *
 * REQUESTS (little endian): "FPRQ", uint32 count, then per request: uint32 n, text[n] (UTF-8), float tempo, pitch,
 * gain, eq_low_db, eq_mid_db, eq_high_db, max_pause, int64 clock_step_ns, int64 first_step_ns (what the first frame
 * takes; 0: clock_step_ns), int32 stop_at_frame (-1: none), int32 hold ('H': 1 waits, 0 starts at once), float ahead
 * ('A': seconds of sound still to be heard), uint32 frame_size, uint32 samples, float samples[samples].
 * OUT: what upstream's host writes for each request, one after the other: blocks of uint32 count + int16[count],
 * ending with uint32 0 (0xFFFFFFFF: refused).
 * PROFILE: upstream's timing log (what FASIH_PROFILE_FILE names), written there when given. */
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <stdbool.h>
#include <string.h>
#include <math.h>
#include <time.h>
#include <unistd.h>
#include <poll.h>

static int64_t fake_ns = 1000LL * 1000000000LL, fake_step_ns = 0, fake_first_ns = 0;
static int64_t fake_reads = 0;                      /* readings in this request: the first is the request's start */
static int fake_clock_gettime(struct timespec *ts) {
    ts->tv_sec = (time_t)(fake_ns / 1000000000LL);
    ts->tv_nsec = (long)(fake_ns % 1000000000LL);
    fake_ns += fake_reads == 0 && fake_first_ns > 0 ? fake_first_ns : fake_step_ns;
    fake_reads++;
    return 0;
}
#define clock_gettime(clk, ts) fake_clock_gettime(ts)
#define main phonon_host_main
#include "phonon_host.c"
#undef main
#undef clock_gettime

static const float *cur_x;
static uint32_t cur_n, cur_frame;
static int32_t cur_stop_at;
static int pipe_w;

static bool fake_speak(void *h, const char *text, FrameFn cb, void *user, PttsResult *out) {
    (void)h; (void)text;
    uint32_t frames = (cur_n + cur_frame - 1) / cur_frame;
    for (uint32_t k = 0; k < frames; k++) {
        if ((int32_t)k == cur_stop_at) { char c = 'C'; if (write(pipe_w, &c, 1) != 1) return false; }
        uint32_t at = k * cur_frame, n = cur_n - at < cur_frame ? cur_n - at : cur_frame;
        if (!cb(cur_x + at, n, user)) return false;
    }
    if (out) { memset(out, 0, sizeof *out); out->frames = frames; out->samples = cur_n; }
    return true;
}
static const char *fake_error(const void *h) { (void)h; return "fake"; }

static int rd_exact(FILE *f, void *p, size_t n) { return fread(p, 1, n, f) == n; }

int main(int argc, char **argv) {
    if (argc != 3 && argc != 4) { fprintf(stderr, "usage: chain_reference REQUESTS OUT [PROFILE]\n"); return 2; }
    FILE *req = fopen(argv[1], "rb");
    if (!req) { perror(argv[1]); return 1; }
    char magic[4];
    uint32_t count;
    if (!rd_exact(req, magic, 4) || memcmp(magic, "FPRQ", 4) || !rd_exact(req, &count, 4)) { fprintf(stderr, "bad requests\n"); return 1; }
    int fds[2];
    if (pipe(fds) != 0 || dup2(fds[0], 0) < 0) { perror("pipe"); return 1; }
    pipe_w = fds[1];
    in_f = stdin;
    out_f = fopen(argv[2], "wb");
    if (!out_f) { perror(argv[2]); return 1; }
    p_speak = fake_speak;
    p_last_error = fake_error;
    if (argc == 4) {
        /* as upstream's main opens FASIH_PROFILE_FILE */
        prof_f = fopen(argv[3], "w");
        if (!prof_f) { perror(argv[3]); return 1; }
        setvbuf(prof_f, NULL, _IOLBF, 4096);
    }
    for (uint32_t r = 0; r < count; r++) {
        uint32_t n;
        float params[7];
        int64_t step, first;
        int32_t stop_at, hold;
        float ahead;
        uint32_t frame, samples;
        if (!rd_exact(req, &n, 4)) return 1;
        char *text = malloc(n + 1);
        if (!rd_exact(req, text, n) || !rd_exact(req, params, sizeof params) || !rd_exact(req, &step, 8) ||
            !rd_exact(req, &first, 8) || !rd_exact(req, &stop_at, 4) || !rd_exact(req, &hold, 4) ||
            !rd_exact(req, &ahead, 4) ||
            !rd_exact(req, &frame, 4) || !rd_exact(req, &samples, 4)) return 1;
        float *x = malloc(sizeof(float) * (samples ? samples : 1));
        if (!rd_exact(req, x, sizeof(float) * samples)) return 1;
        /* the request as the driver sends it after its 'S' */
        size_t len = 4 + n + sizeof params;
        unsigned char *msg = malloc(len);
        memcpy(msg, &n, 4); memcpy(msg + 4, text, n); memcpy(msg + 4 + n, params, sizeof params);
        if (write(pipe_w, msg, len) != (ssize_t)len) return 1;
        free(msg);
        cur_x = x; cur_n = samples; cur_frame = frame ? frame : 1920; cur_stop_at = stop_at;
        fake_step_ns = step; fake_first_ns = first; fake_reads = 0;
        hold_mode = hold ? 1 : 0;                   /* what the driver's 'H' does */
        next_ahead = isfinite(ahead) && ahead > 0 && ahead < 60 ? ahead : 0;       /* and its 'A' */
        if (speak() < 0) {
            /* a stop leaves the 'C' it read; nothing else ends a request this way here */
            fprintf(stderr, "request %u: the host would exit\n", r);
            return 1;
        }
        fflush(out_f);
        free(x);
        free(text);
    }
    fclose(out_f);
    if (prof_f) fclose(prof_f);
    return 0;
}
