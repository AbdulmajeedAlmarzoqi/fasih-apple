#pragma once
#include <stdint.h>
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct FTinyModel FTinyModel;
FTinyModel *ftiny_open(const char *path, int threads);
void ftiny_close(FTinyModel *model);
void ftiny_stop(FTinyModel *model);
/// Returns malloc-owned mono 24 kHz PCM. The caller frees it.
float *ftiny_run(FTinyModel *model, const int64_t *tokens, const int64_t *stress, int64_t count,
                 int64_t speaker, float speed, float shift, float range, size_t *length);
#ifdef __cplusplus
}
#endif
