/* CESpeakNG: eSpeak NG 1.52.0's configure results (src/libespeak-ng/config.h.in), written by hand for text to
 * phonemes only. Every vendored source includes "config.h" first; this folder is on the target's header search path.
 *
 * Left out, as none of them takes part in turning text into phonemes: audio output (pcaudiolib), the asynchronous
 * mode (its thread and command queue), MBROLA (it starts a process), the Klatt and speech-player synthesizers, and
 * sonic. eSpeak NG's own sources choose these with the USE_* switches below. */
#ifndef CESPEAKNG_CONFIG_H
#define CESPEAKNG_CONFIG_H

#define HAVE_MKSTEMP 1

#define USE_ASYNC 0
#define USE_KLATT 0
#define USE_LIBPCAUDIO 0
#define USE_LIBSONIC 0
#define USE_MBROLA 0
#define USE_SPEECHPLAYER 0

#define PACKAGE_VERSION "1.52.0"

/* eSpeak NG's CMake build compiles in its install folder (src/libespeak-ng/CMakeLists.txt), which eSpeak uses when the
 * path it is given does not exist and the ESPEAK_DATA_PATH and HOME folders hold no data either. There is none here:
 * fasih_espeak_init checks the data folder before eSpeak sees it. */
#define PATH_ESPEAK_DATA ""

/* eSpeak NG keeps its data path in a 160-byte buffer on POSIX systems (speech.h): too short for a resource bundle in an
 * app extension on iOS (/private/var/containers/Bundle/Application/<UUID>/<app>/PlugIns/<appex>/<bundle>/...). The
 * buffers built from it are sized from it (sizeof(path_home) + ...). */
#define N_PATH_HOME 1024

#endif
