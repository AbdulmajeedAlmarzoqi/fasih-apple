/* The engine's generated spectrum, frame by frame, for the voice trainer (this project's own change to the engine,
   rhvoice/patches/fasih-apple-mgc-capture.patch; see README.md). */
#ifndef FASIH_CAPTURE_H
#define FASIH_CAPTURE_H
#ifdef __cplusplus
extern "C" {
#endif

/* Every spectrum frame the engine generates on the calling thread is given to sink (count values: the voice's
   mel-cepstrum), as the original trainer's RHVOICE_DUMP_MGC writes them to a file, until sink is set to NULL. */
void fasih_mgc_capture(void (*sink)(const float* frame, unsigned int count, void* user), void* user);

#ifdef __cplusplus
}
#endif
#endif
