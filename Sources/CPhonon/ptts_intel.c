// Phonon on an Intel Mac: Gradium's compiled core (PhononCore.xcframework, from the ptts package) is built for Apple
// silicon only, while Fasih for Mac is a universal app. In its x86_64 half, the core's functions that the package's
// Swift code (PhononTTS) calls are these, which load nothing and say why: Phonon voices need Apple silicon. Fasih's own
// code never calls them (FasihPhonon is compiled out there, `#if arch(arm64)`); they only let the x86_64 half link.
// On arm64 this file is empty, and the real core is linked. (The Mac targets also pass -w to the x86_64 link only, for
// the linker's note that it ignored the core's arm64 objects there: App/project.yml.)
#if defined(__x86_64__)
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct PttsHandle PttsHandle;
typedef struct PttsStt PttsStt;
typedef struct PttsSttSession PttsSttSession;
typedef struct {
    uint32_t frames;
    size_t samples;
    double ttfa_ms;
    double total_ms;
} PttsResult;
typedef bool (*PttsFrameFn)(const float *pcm, size_t n, void *user);
typedef void (*PttsWordFn)(const char *text, double start_s, double end_s, void *user);

static const char *const unsupported = "Phonon voices need a Mac with Apple silicon";
static const char nothing[2] = {0, 0};

PttsHandle *ptts_new(const char *dir, uint32_t unit, const char *lang) { (void)dir; (void)unit; (void)lang; return NULL; }
bool ptts_speak(PttsHandle *h, const char *text, PttsFrameFn cb, void *user, PttsResult *out) {
    (void)h; (void)text; (void)cb; (void)user; (void)out;
    return false;
}
const char *ptts_voices(const PttsHandle *h) { (void)h; return nothing; }
bool ptts_set_voice(PttsHandle *h, const char *name) { (void)h; (void)name; return false; }
bool ptts_add_voice(PttsHandle *h, const char *name, const char *path) { (void)h; (void)name; (void)path; return false; }
bool ptts_set_language(PttsHandle *h, const char *lang) { (void)h; (void)lang; return false; }
const char *ptts_languages(const PttsHandle *h) { (void)h; return nothing; }
bool ptts_set_temperature(PttsHandle *h, float temperature) { (void)h; (void)temperature; return false; }
void ptts_set_seed(PttsHandle *h, uint64_t seed) { (void)h; (void)seed; }
const char *ptts_last_error(const PttsHandle *h) { (void)h; return unsupported; }
void ptts_free(PttsHandle *h) { (void)h; }

PttsStt *ptts_stt_new(const char *dir) { (void)dir; return NULL; }
uint32_t ptts_stt_sample_rate(const PttsStt *h) { (void)h; return 0; }
double ptts_stt_delay(const PttsStt *h) { (void)h; return 0; }
const char *ptts_stt_languages(const PttsStt *h) { (void)h; return nothing; }
size_t ptts_stt_inactivity_windows(const PttsStt *h, float *windows_s, size_t capacity) {
    (void)h; (void)windows_s; (void)capacity;
    return 0;
}
PttsSttSession *ptts_stt_session_new(const PttsStt *h, uint32_t sample_rate) { (void)h; (void)sample_rate; return NULL; }
bool ptts_stt_push(PttsSttSession *s, const float *pcm, size_t n, PttsWordFn cb, void *user) {
    (void)s; (void)pcm; (void)n; (void)cb; (void)user;
    return false;
}
bool ptts_stt_flush(PttsSttSession *s, PttsWordFn cb, void *user) { (void)s; (void)cb; (void)user; return false; }
size_t ptts_stt_inactivity(const PttsSttSession *s, float *probabilities, size_t capacity) {
    (void)s; (void)probabilities; (void)capacity;
    return 0;
}
const char *ptts_stt_last_error(void) { return unsupported; }
void ptts_stt_session_free(PttsSttSession *s) { (void)s; }
void ptts_stt_free(PttsStt *h) { (void)h; }
#else
// (an empty file is not a valid translation unit in ISO C)
typedef int fasih_ptts_intel_unused;
#endif
