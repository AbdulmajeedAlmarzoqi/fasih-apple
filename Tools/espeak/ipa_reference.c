/* The reference for Tests/FasihESpeakTests: a stock eSpeak NG library called as upstream Fasih 2.2's neural host calls it
 * (addon_src/neural_host/neural_host.c: espeak_Initialize, espeak_SetVoiceByName, then phonemes()).
 * usage: ipa_reference DATA_PATH [VOICE] < texts   (one text per line, "\n" in it for a line break and "\\" for "\";
 * prints one IPA per line). Built and run by reference.sh. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <espeak-ng/speak_lib.h>

/* upstream's phonemes(), on one text */
static char *phonemes(const char *t) {
    size_t n = strlen(t);
    size_t cap = 4 * n + 64, len = 0;
    char *o = malloc(cap);
    const void *p = t;
    while (p && *(const char *)p) {
        const char *r = espeak_TextToPhonemes(&p, 1 /* utf-8 */, 0x02 /* IPA */);
        if (!r) continue;
        size_t l = strlen(r);
        if (len + l + 2 > cap) { cap = (len + l) * 2 + 64; o = realloc(o, cap); }
        if (len) o[len++] = ' ';
        memcpy(o + len, r, l);
        len += l;
    }
    o[len] = 0;
    return o;
}

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: ipa_reference DATA_PATH [VOICE] < texts\n");
        return 2;
    }
    if (espeak_Initialize(AUDIO_OUTPUT_SYNCHRONOUS, 0, argv[1], 0) <= 0
        || espeak_SetVoiceByName(argc > 2 ? argv[2] : "en-us") != 0) {
        fprintf(stderr, "ipa_reference: eSpeak NG could not be loaded\n");
        return 1;
    }
    static char line[1 << 16], text[1 << 16];
    while (fgets(line, sizeof line, stdin)) {
        size_t k = 0;
        for (const char *s = line; *s && *s != '\n'; s++) {
            if (s[0] == '\\' && s[1] == 'n') { text[k++] = '\n'; s++; }
            else if (s[0] == '\\' && s[1] == '\\') { text[k++] = '\\'; s++; }
            else text[k++] = *s;
        }
        text[k] = 0;
        char *ipa = phonemes(text);
        printf("%s\n", ipa);
        free(ipa);
    }
    return 0;
}
