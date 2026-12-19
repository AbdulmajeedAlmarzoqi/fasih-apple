// See include/CPhononVoice.h. C rather than Swift for its speed in a development build (thirty million products).
#include "CPhononVoice.h"
#include <math.h>
#include <string.h>

void fasih_phonon_project(const float *latents, size_t frames, const float *weights, size_t width, float *by_channel, float *out) {
    // by channel, so that the inner loop runs over neighbours
    for (size_t row = 0; row < width; row++)
        for (size_t c = 0; c < width; c++) by_channel[c * width + row] = weights[row * width + c];
    memset(out, 0, frames * width * sizeof(float));
    for (size_t t = 0; t < frames; t++) {
        float *restrict sum = out + t * width;
        for (size_t c = 0; c < width; c++) {
            const float value = latents[c * frames + t];
            const float *restrict column = by_channel + c * width;
            for (size_t j = 0; j < width; j++) sum[j] = fmaf(value, column[j], sum[j]);
        }
    }
}
