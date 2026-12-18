/* Convert to Audio: the Opus encoder's set-up (see include/fasih_audio.h). */
#include "fasih_audio.h"
#include "opus.h"

void *fa_opus_open(int rate, int bitrate, int *error)
{
  int err = 0;
  OpusEncoder *o = opus_encoder_create(rate, 1, OPUS_APPLICATION_AUDIO, &err);
  if (error) *error = err;
  if (!o || err != OPUS_OK) return 0;
  opus_encoder_ctl(o, OPUS_SET_BITRATE(bitrate));
  opus_encoder_ctl(o, OPUS_SET_SIGNAL(OPUS_SIGNAL_VOICE));
  opus_encoder_ctl(o, OPUS_SET_COMPLEXITY(10));
  return o;
}

int fa_opus_lookahead(void *encoder)
{
  opus_int32 lookahead = 0;
  opus_encoder_ctl((OpusEncoder *)encoder, OPUS_GET_LOOKAHEAD(&lookahead));
  return (int)lookahead;
}

int fa_opus_encode(void *encoder, const int16_t *pcm, int frame, unsigned char *out, int capacity)
{
  /* Fasih 2.23: no encoder or no buffers is an error, not a crash (libopus checks the frame size itself) */
  if (!encoder || !pcm || !out || capacity <= 0 || frame <= 0) return OPUS_BAD_ARG;
  return opus_encode((OpusEncoder *)encoder, (const opus_int16 *)pcm, frame, out, capacity);
}

void fa_opus_close(void *encoder)
{
  if (encoder) opus_encoder_destroy((OpusEncoder *)encoder);
}

const char *fa_opus_version(void) { return opus_get_version_string(); }
