/* The voice trainer's pruning statistics (this project's own code; see README.md). */
#ifndef FASIH_USAGE_H
#define FASIH_USAGE_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

/* fasih-us-usage: each of count sentences (the aligned full-context label file of a recording, its index utt[k] in
   the voice and its type 's', 'q' or 'e') is spoken by the premium voice in voice_dir without its own recording;
   uses[unit] counts how often each of the voice's nunits units was chosen. Returns 0, or -1 with a message. */
int fasih_units_usage(const char* voice_dir, int count, const int64_t* utt, const char* const* label_files,
                      const char* types, uint32_t* uses, unsigned long nunits, char* error, unsigned long error_size);

#ifdef __cplusplus
}
#endif
#endif
