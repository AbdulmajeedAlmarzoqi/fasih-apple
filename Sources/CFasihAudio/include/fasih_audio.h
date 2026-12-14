/* Convert to Audio: the Opus encoder's set-up, which Swift cannot do itself (opus_encoder_ctl is variadic).
   The functions and settings of Fasih 2.2's fasih_audio.c (addon_src/audio/src, Riad Assoum, GPL-3.0). */
#ifndef FASIH_AUDIO_H
#define FASIH_AUDIO_H

#include <stdint.h>

/* A mono Opus encoder for speech at `rate` (8000, 12000, 16000, 24000 or 48000 Hz) and `bitrate` (bits per
   second), at the highest complexity; NULL (and the Opus error in *error) if it cannot be made. */
void *fa_opus_open(int rate, int bitrate, int *error);

/* The samples at `rate` the encoder delays its output by (its lookahead). */
int fa_opus_lookahead(void *encoder);

/* Encodes one frame of `frame` samples into `out` (at most `capacity` bytes): the packet's length, or a negative
   Opus error. */
int fa_opus_encode(void *encoder, const int16_t *pcm, int frame, unsigned char *out, int capacity);

void fa_opus_close(void *encoder);

/* libopus's version string, for the vendor field of a file's OpusTags. */
const char *fa_opus_version(void);

#endif
