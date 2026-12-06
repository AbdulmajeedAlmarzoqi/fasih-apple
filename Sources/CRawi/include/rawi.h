// CRawi: Fasih's Rawi Arabic diacritizer, computed natively.
//
// Rawi (TigreGotico, Apache-2.0; fine-tuned for Fasih by Riad Assoum) is a character
// embedding, two bidirectional LSTM layers and two output heads. The NVDA add-on runs
// its ONNX graph through ONNX Runtime in a helper process; here the same arithmetic runs
// in process with Accelerate, from weights exported by Tools/rawi/export_rawi.py.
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
/// into `classes` (0 = no mark), exactly as the ONNX graph's `gated_cls` output.
/// Thread-safe: the model is never modified. Returns 0, or -1 if memory ran out.
int rawi_run(const rawi_model *model, const int32_t *ids, size_t count, int32_t *classes);

/// Like rawi_run, and also writes into `conf` (when not NULL) how sure the model is of each
/// character's class, as Fasih 2.1's native engine reports it for Rawi + Barq: with a mark,
/// min(sigmoid(presence), the value head's largest softmax probability); without, 1 - sigmoid(presence).
int rawi_run_conf(const rawi_model *model, const int32_t *ids, size_t count, int32_t *classes, float *conf);

#ifdef __cplusplus
}
#endif

#endif
