/* Sonic (Bill Cox, Apache 2.0), the speed changer of Fasih's own voices, as RHVoice vendors it
   (Sources/CRHVoice/rhvoice/src/third-party/sonic): its public names prefixed for CPhonon, so this copy and RHVoice's
   link into one app side by side. Included before sonic.h by sonic_unit.c and chain.c. */
#ifndef FASIH_PHONON_SONIC_NAMES_H
#define FASIH_PHONON_SONIC_NAMES_H
#define sonicCreateStream fp_sonicCreateStream
#define sonicDestroyStream fp_sonicDestroyStream
#define sonicWriteFloatToStream fp_sonicWriteFloatToStream
#define sonicWriteShortToStream fp_sonicWriteShortToStream
#define sonicWriteUnsignedCharToStream fp_sonicWriteUnsignedCharToStream
#define sonicReadFloatFromStream fp_sonicReadFloatFromStream
#define sonicReadShortFromStream fp_sonicReadShortFromStream
#define sonicReadUnsignedCharFromStream fp_sonicReadUnsignedCharFromStream
#define sonicFlushStream fp_sonicFlushStream
#define sonicSamplesAvailable fp_sonicSamplesAvailable
#define sonicGetSpeed fp_sonicGetSpeed
#define sonicSetSpeed fp_sonicSetSpeed
#define sonicGetPitch fp_sonicGetPitch
#define sonicSetPitch fp_sonicSetPitch
#define sonicGetRate fp_sonicGetRate
#define sonicSetRate fp_sonicSetRate
#define sonicGetVolume fp_sonicGetVolume
#define sonicSetVolume fp_sonicSetVolume
#define sonicGetChordPitch fp_sonicGetChordPitch
#define sonicSetChordPitch fp_sonicSetChordPitch
#define sonicGetQuality fp_sonicGetQuality
#define sonicSetQuality fp_sonicSetQuality
#define sonicGetSampleRate fp_sonicGetSampleRate
#define sonicSetSampleRate fp_sonicSetSampleRate
#define sonicGetNumChannels fp_sonicGetNumChannels
#define sonicSetNumChannels fp_sonicSetNumChannels
#define sonicChangeFloatSpeed fp_sonicChangeFloatSpeed
#define sonicChangeShortSpeed fp_sonicChangeShortSpeed
#endif
