// CSonic: Sonic (Bill Cox, Apache 2.0), the speed changer of Fasih's own voices, as RHVoice vendors it
// (Sources/CRHVoice/rhvoice/src/third-party/sonic), compiled once more under these names for the Phonon chain (CPhonon)
// and the neural voices (CNeural), so it links into one app beside RHVoice's own copy. Sonic changes the speed by
// dropping or repeating whole pitch periods it finds in the sound, which keeps speech smooth at a screen reader's rates.
#ifndef FASIH_SONIC_H
#define FASIH_SONIC_H

typedef struct sonicStreamStruct *fasih_sonic_stream;

/// A stream of `sample_rate` Hz, mono or not; NULL when memory runs out.
fasih_sonic_stream fasih_sonicCreateStream(int sampleRate, int numChannels);
void fasih_sonicDestroyStream(fasih_sonic_stream stream);
/// The speed (1: as it is), the pitch (1: as it is; the speed stays), and the quality (0: Sonic's faster pitch search; 1: the full search, as Fasih's premium voices).
void fasih_sonicSetSpeed(fasih_sonic_stream stream, float speed);
void fasih_sonicSetPitch(fasih_sonic_stream stream, float pitch);
void fasih_sonicSetQuality(fasih_sonic_stream stream, int quality);
/// Gives samples; 0 when memory runs out.
int fasih_sonicWriteFloatToStream(fasih_sonic_stream stream, float *samples, int numSamples);
/// Makes what is still held come out (the end of the sound); 0 when memory runs out.
int fasih_sonicFlushStream(fasih_sonic_stream stream);
int fasih_sonicSamplesAvailable(fasih_sonic_stream stream);
/// Takes up to `maxSamples` samples; how many were taken.
int fasih_sonicReadFloatFromStream(fasih_sonic_stream stream, float *samples, int maxSamples);

#endif
