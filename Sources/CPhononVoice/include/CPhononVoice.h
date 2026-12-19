// A Phonon voice's speaker projection (FasihPhononImport's PhononProjection).
#ifndef CPHONONVOICE_H
#define CPHONONVOICE_H
#include <stddef.h>

// out [frames, width] = transpose(latents [width, frames]) x transpose(weights [width, width]), as Gradium's loader
// projects a voice. Each value is summed channel by channel, every product fused into the sum: the order and the rounding
// that give the voices of Gradium's Core ML export bit for bit, and the same on every device (a matrix library's order is
// its own). `by_channel`: room for width x width values.
void fasih_phonon_project(const float *latents, size_t frames, const float *weights, size_t width, float *by_channel, float *out);

#endif
