// CESpeakNG: eSpeak NG 1.52.0 (GPL-3.0), English only, for the English neural voices' phonemes (IPA).
// The C API Swift sees; eSpeak NG's own API stays inside the target. See Sources/CESpeakNG/README.md.
#ifndef FASIH_ESPEAK_H
#define FASIH_ESPEAK_H

#ifdef __cplusplus
extern "C" {
#endif

#pragma clang assume_nonnull begin

/// Starts eSpeak NG with the data in `data_path`: its espeak-ng-data folder, or the folder holding one (as eSpeak
/// itself takes it). Returns 1 when eSpeak is ready, 0 when it is not.
/// It starts once per process: after a start, or after eSpeak refused the data (another version, damaged files), every
/// call returns that result whatever its path. A path without eSpeak's data (or longer than 900 bytes) changes nothing
/// and returns 0, so a later call can give the right one. eSpeak NG reads the data into memory (about 0.8 MB).
/// Thread-safe.
int fasih_espeak_init(const char *data_path);

/// The IPA of UTF-8 text as Fasih 2.2's neural host makes it: eSpeak NG's espeak_TextToPhonemes (UTF-8 text, IPA) clause
/// by clause until the text is read, the clauses joined by one space. Each text is read as a fresh eSpeak reads it, so
/// the result depends on the text and the voice only. `voice` is an eSpeak voice name ("en-us" when NULL or empty; the
/// data holds the English voices). Returns a NUL-terminated string the caller frees with free():
/// empty for an empty text or one without words. Returns NULL when eSpeak has not started, the voice is unknown or
/// memory runs out. Thread-safe: eSpeak NG keeps global state, so calls take turns.
char *_Nullable fasih_espeak_ipa(const char *utf8, const char *_Nullable voice);

/// Tiny-voca separates phones with underscores and uses native names for Mandarin tones.
char *_Nullable fasih_espeak_tokens(const char *utf8, const char *voice, int native_names);

#pragma clang assume_nonnull end

#ifdef __cplusplus
}
#endif

#endif
