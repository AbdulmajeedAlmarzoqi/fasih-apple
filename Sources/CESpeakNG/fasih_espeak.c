// CESpeakNG: the C API of include/fasih_espeak.h over the vendored eSpeak NG (see README.md).
#include "units/espeak_names.h"   // eSpeak NG's external names carry a prefix in this target (vendor.sh)

#include "fasih_espeak.h"
#include "config.h"   // port/config.h: N_PATH_HOME

#include <espeak-ng/espeak_ng.h>
#include <espeak-ng/speak_lib.h>
#include <locale.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

// eSpeak NG keeps its state in globals (the voice, the translator, the text decoder, the buffer
// espeak_TextToPhonemes returns): every call into it holds this lock.
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static int started;            // 0: not yet, 1: ready, -1: eSpeak refused its data (for good)
static char voice_now[40];     // the voice eSpeak has, "" when none was set or the last one failed

enum { MAX_PATH = 900 };       // within eSpeak's buffers: N_PATH_HOME, and its paths below it (voices.c)
_Static_assert(MAX_PATH + 100 < N_PATH_HOME, "eSpeak NG's path buffers are too small for MAX_PATH");

static int is_file(const char *dir, const char *name) {
    char path[MAX_PATH + 32];
    struct stat st;
    snprintf(path, sizeof path, "%s/%s", dir, name);
    return stat(path, &st) == 0 && S_ISREG(st.st_mode);
}

static int is_dir(const char *path) {
    struct stat st;
    return stat(path, &st) == 0 && S_ISDIR(st.st_mode);
}

// What espeak_ng_InitializePath would take, as its check_data_path does: <path>/espeak-ng-data when that is a folder,
// else the path itself. 1 when that folder holds eSpeak's data; otherwise eSpeak would look elsewhere (ESPEAK_DATA_PATH,
// $HOME/espeak-ng-data), which it must never do here.
static int has_data(const char *path) {
    char sub[MAX_PATH + 32];
    if (strlen(path) > MAX_PATH) return 0;
    snprintf(sub, sizeof sub, "%s/espeak-ng-data", path);
    const char *dir = is_dir(sub) ? sub : path;
    return is_file(dir, "phontab") && is_file(dir, "phonindex") && is_file(dir, "phondata")
        && is_file(dir, "intonations");
}

// What espeak_Initialize(AUDIO_OUTPUT_SYNCHRONOUS, 0, path, 0) does (upstream's neural_host), without its exit(1) when
// the data is refused.
static int start(const char *path) {
    // espeak_ng_Initialize sets the process's LC_CTYPE to a UTF-8 locale for libc's wide-character classes, which
    // eSpeak NG does not use when built with its compat headers (they map them to ucd-tools): the app's is put back.
    const char *was = setlocale(LC_CTYPE, NULL);
    char *saved = was ? strdup(was) : NULL;
    espeak_ng_InitializePath(path);
    espeak_ng_ERROR_CONTEXT context = NULL;
    espeak_ng_STATUS status = espeak_ng_Initialize(&context);
    if (context) espeak_ng_ClearErrorContext(&context);
    if (status == ENS_OK) status = espeak_ng_InitializeOutput(ENOUTPUT_MODE_SYNCHRONOUS, 0, NULL);
    if (saved) {
        setlocale(LC_CTYPE, saved);
        free(saved);
    }
    return status == ENS_OK ? 1 : -1;
}

int fasih_espeak_init(const char *data_path) {
    pthread_mutex_lock(&lock);
    if (started == 0 && has_data(data_path)) started = start(data_path);
    int ready = started == 1;
    pthread_mutex_unlock(&lock);
    return ready;
}

static int set_voice(const char *voice) {
    if (strcmp(voice, voice_now) == 0) return 1;
    voice_now[0] = 0;
    if (espeak_ng_SetVoiceByName(voice) != ENS_OK) return 0;
    strcpy(voice_now, voice);   // shorter than voice_now: checked by fasih_espeak_ipa
    return 1;
}

// eSpeak NG's own reset at the start of a text (translate.c; espeak_Synth calls it, espeak_TextToPhonemes does not)
void InitText(int control);

// upstream's phonemes() (neural_host.c), on one text
static char *phonemes(const char *t, int mode) {
    size_t n = strlen(t);
    size_t cap = 4 * n + 64, len = 0;
    char *o = malloc(cap);
    if (!o) return NULL;
    // Every text starts as a fresh eSpeak would read it. espeak_TextToPhonemes keeps its reader's state from one text to
    // the next: a character it read ahead at the end of one (the quote of `"Goodbye!"`) begins the next, which then
    // loses or changes words. Upstream's long-running host has this, but there its texts come one by one in order;
    // here texts come from any thread, between other voices, and each must give one result.
    InitText(0);
    const void *p = t;
    while (p && *(const char *)p) {
        const char *r = espeak_TextToPhonemes(&p, 1 /* UTF-8 */, mode);
        // NULL: eSpeak could not decode the rest, and p has not moved (upstream's `continue` would never end)
        if (!r) break;
        size_t l = strlen(r);
        if (len + l + 2 > cap) {
            cap = (len + l) * 2 + 64;
            char *bigger = realloc(o, cap);
            if (!bigger) {
                free(o);
                return NULL;
            }
            o = bigger;
        }
        if (len) o[len++] = ' ';
        memcpy(o + len, r, l);
        len += l;
    }
    o[len] = 0;
    return o;
}

char *fasih_espeak_ipa(const char *utf8, const char *voice) {
    if (!voice || !*voice) voice = "en-us";
    if (strlen(voice) >= sizeof voice_now) return NULL;
    char *ipa = NULL;
    pthread_mutex_lock(&lock);
    if (started == 1 && set_voice(voice)) ipa = phonemes(utf8, 2);
    pthread_mutex_unlock(&lock);
    return ipa;
}

char *fasih_espeak_tokens(const char *utf8, const char *voice, int native_names) {
    if (!voice || !*voice || strlen(voice) >= sizeof voice_now) return NULL;
    pthread_mutex_lock(&lock);
    char *result = NULL;
    if (started == 1 && set_voice(voice))
        result = phonemes(utf8, (native_names ? 0 : 2) | ('_' << 8));
    pthread_mutex_unlock(&lock);
    return result;
}
