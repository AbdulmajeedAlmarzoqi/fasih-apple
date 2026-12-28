// CRawi: Fasih's Rawi Arabic diacritizer, computed natively.
//
// Rawi (TigreGotico, Apache-2.0; fine-tuned for Fasih by Riad Assoum) is a character
// embedding, two bidirectional LSTM layers and two output heads. Like Fasih 3.1.2's
// rawi_native.c, this runs in process. On Apple devices it uses Accelerate
// with the same weights in Fasih's RAWN container
// (third_party/rawi/rawi_fasih.rawn), version 1 (float32), 2 (float16) or 3 (Fasih 2.23:
// a kind per tensor, int8 with one scale per row in the file Fasih ships).
//
// A version 1 file's weights are its own mapped pages. A version 2 or 3 file is worked out
// into floats at load, as rawi_native.c does on a processor without AVX2 (an int8 weight
// times its row's scale), and kept in purgeable memory that is volatile between runs: it
// does not count against the process while no run is in progress, and if the system takes
// it back, the next run works it out again from the mapped file.
#ifndef CRAWI_RAWI_H
#define CRAWI_RAWI_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct rawi_model rawi_model;

/// Maps the weight file (read-only, shared). NULL if it is missing or malformed.
rawi_model *rawi_load(const char *path);
void rawi_free(rawi_model *model);

/// Vocabulary size (ids must be below it) and number of mark classes.
uint32_t rawi_vocab_size(const rawi_model *model);
uint32_t rawi_class_count(const rawi_model *model);

/// Runs the model over `count` character ids and writes one mark class per character
/// into `classes` (0 = no mark): argmax of the value head where the presence head is
/// above 0, as rawi_native.c does. Thread-safe. Returns 0, or -1 if memory ran out.
int rawi_run(rawi_model *model, const int32_t *ids, size_t count, int32_t *classes);

/// Like rawi_run, and also writes into `conf` (when not NULL) how sure the model is of each
/// character's class, as Fasih 2.1's native engine reports it for Rawi + Barq: with a mark,
/// min(sigmoid(presence), the value head's largest softmax probability); without, 1 - sigmoid(presence).
int rawi_run_conf(rawi_model *model, const int32_t *ids, size_t count, int32_t *classes, float *conf);

/// As above, polling a per-request callback before and during inference. The callback and
/// context are not retained. Returns 1 on cancellation, without producing any output.
typedef int (*rawi_cancel_fn)(void *context);
int rawi_run_interruptible(rawi_model *model, const int32_t *ids, size_t count, int32_t *classes,
                           float *conf, rawi_cancel_fn cancelled, void *context);

#ifdef __cplusplus
}
#endif

#endif
