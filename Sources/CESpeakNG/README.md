# CESpeakNG

[eSpeak NG](https://github.com/espeak-ng/espeak-ng) 1.52.0 (GPL-3.0-or-later, see `COPYING`), English only, for the
English neural voices: nipponjo's MixerTTS models trained on LJ Speech read IPA, which eSpeak NG makes from the text,
as upstream Fasih 2.2 does on Windows. Only eSpeak's text-to-phonemes code is built: no audio, no synthesis is ever run.
Swift code uses it through `FasihESpeak` (`ESpeak.ipa`), which carries eSpeak's English data as resources
(`Sources/FasihESpeak/espeak-ng-data`).

Everything here except this file, `port/config.h`, `fasih_espeak.c` and `include/` is produced by `vendor.sh`, and so is
`Sources/FasihESpeak/espeak-ng-data`:

```
Sources/CESpeakNG/vendor.sh [espeak-ng-1.52.0.tar.gz]   # from FasihApple/; downloads the archive without one
```

## The version, and how it matches upstream's

Upstream (Fasih 2.2, `addon_src/globalPlugins/fasihVoices.py`, `NEURAL_CATALOGUE`) downloads eSpeak NG as the wheel
`espeakng_loader-0.2.4-py3-none-win_amd64.whl` (SHA-256 `41f1e08a…7abd7`, checked), keeps its `espeak-ng.dll` and its
`espeak-ng-data` with `en_dict` as the only dictionary, and its neural host (`addon_src/neural_host/neural_host.c`) calls
`espeak_Initialize(AUDIO_OUTPUT_SYNCHRONOUS, 0, "espeak-ng-data", 0)`, `espeak_SetVoiceByName("en-us")`, then
`espeak_TextToPhonemes(&p, 1 /* UTF-8 */, 0x02 /* IPA */)` until the text is read, joining the clauses with one space.

- The wheel's DLL reports version 1.52.0, and the CI of espeakng-loader (github.com/thewh1teagle/espeakng-loader,
  `.github/workflows/build.yml`) builds it and its data from `git clone -b 1.52.0` of eSpeak NG with its own CMake.
- The source here is that tag: https://github.com/espeak-ng/espeak-ng/archive/refs/tags/1.52.0.tar.gz, SHA-256
  `bb4338102ff3b49a81423da8a1a158b420124b055b60fa76cfb4b18677130a23` (the sum Homebrew pins too), commit
  `4870adfa25b1a32b4361592f1be8a40337c58d6c`.
- The English data `vendor.sh` compiles from it (`phontab`, `phonindex`, `phondata`, `intonations`, `en_dict`) equals
  the wheel's byte for byte; `vendor.sh` stops if it does not, and `ESpeakTests.testDataIsUpstreams` checks the copy
  the app carries. The voice files are eSpeak's own, unchanged.
- `Tests/FasihESpeakTests` compare `ESpeak.ipa` with a stock eSpeak NG 1.52.0 (its own CMake build, default options)
  called exactly as the neural host calls it, with the wheel's data (`Tools/espeak/reference.sh`, `ipa_reference.c`).

## Where each part comes from

| Path | Source |
|---|---|
| `espeak-ng/src/libespeak-ng` | eSpeak NG 1.52.0's library: the 24 sources text to phonemes needs, every header of the folder |
| `espeak-ng/src/include` | Its public headers (`espeak-ng/`, `espeak/`) and its `compat/` shims, as its build uses them |
| `espeak-ng/src/ucd-tools` | ucd-tools (Reece H. Dunn, GPL-3.0-or-later, tables from the Unicode Character Database: `espeak-ng/COPYING.UCD`) as eSpeak NG 1.52.0 carries it: `case.c`, `categories.c`, `ctype.c`, `proplist.c`, `ucd.h` |
| `COPYING`, `espeak-ng/COPYING.APACHE`, `espeak-ng/COPYING.UCD`, `espeak-ng/README.md` | eSpeak NG's license texts (GPL-3.0; `compat/endian.h` is public domain or BSD, MIT or Apache) and README |
| `units/` | Generated: one file per compiled source (below), `third_party_warnings.h`, `espeak_names.h` |
| `port/config.h` | This project's configuration (below) |
| `fasih_espeak.c`, `include/fasih_espeak.h` | This project's C API (below) |
| `../FasihESpeak/espeak-ng-data` | eSpeak NG 1.52.0's English data, compiled by `vendor.sh` (below) |

No vendored source file is edited.

## What is left out, and why

eSpeak NG's library (`src/libespeak-ng/CMakeLists.txt`) minus everything text to phonemes does not use:

- Audio output (pcaudiolib, `USE_LIBPCAUDIO 0`): the app plays nothing through eSpeak.
- The asynchronous mode (`USE_ASYNC 0`: `event.c`, `fifo.c`, `espeak_command.c`, a thread and a queue).
- MBROLA (`USE_MBROLA 0`: `mbrowrap.c` forks and runs a process, which iOS forbids; `synth_mbrola.c`, `compilembrola.c`).
- The Klatt and speech-player synthesizers (`USE_KLATT 0`, `USE_SPEECHPLAYER 0`: `klatt.c`, `sPlayer.c`, the C++
  `speechPlayer/`) and sonic (`USE_LIBSONIC 0`): sound only. The one phoneme condition that asks for Klatt
  (`KlattSynth`, `synthdata.c`) is false for the English voices either way.
- The data compiler (`compiledata.c`, `spect.c`, `ieee80.c`): the data is compiled by `vendor.sh`, not on the device.
  `compiledict.c` stays: `dictionary.c` uses its `DecodeRule` and `print_dictionary_flags` (rule tracing, never on).
- The command-line programs, the tests, the documentation, Windows' `getopt.c`, ucd-tools' `scripts.c` and `tostring.c`.
- Every language but English. The data holds `phontab`, `phonindex` and `phondata` (every language's phoneme tables in
  one compiled file each: they are kept whole, as upstream does), `intonations`, `en_dict` and eSpeak's English voices
  `lang/gmw/en`, `en-029`, `en-GB-scotland`, `en-GB-x-gbclan`, `en-GB-x-gbcwmd`, `en-GB-x-rp`, `en-US`, `en-US-nyc` (not
  `en-Shaw`, which reads the Shavian alphabet): 829,197 bytes. Not `phondata-manifest`, `voices/!v` (variants) nor the
  other dictionaries, which upstream drops too.

## How it is built

- `port/config.h` is `config.h.in`'s result, by hand: the `USE_*` switches above, `HAVE_MKSTEMP 1`, `PACKAGE_VERSION`
  "1.52.0", and two values eSpeak's build would otherwise set: `PATH_ESPEAK_DATA` "" (no compiled-in data folder; the
  path is checked before eSpeak sees it, so eSpeak never falls back to `ESPEAK_DATA_PATH` or `$HOME`) and `N_PATH_HOME`
  1024 (eSpeak's own 160-byte path buffer is too short for a resource bundle inside an app extension on iOS; every
  buffer built from a path is sized from it).
- `-fwrapv` (`Package.swift`), as eSpeak NG's own build compiles it. Its other flags are about warnings and symbol
  visibility.
- The header search paths are eSpeak's: `src/include`, `src/include/compat` (its shims; `wctype.h` maps the wide
  character classes to ucd-tools, so eSpeak's character classes do not depend on the C library's locale) and ucd-tools' include.
- `units/` holds one file per compiled source. Each includes `units/third_party_warnings.h`, then
  `units/espeak_names.h`, then the source in `espeak-ng/src`, so the warnings below are silenced for this target only
  without `unsafeFlags`, and every external name eSpeak defines gets the prefix `fasih_esng_` (286 of them, such as
  `voice`, `translator`, `speed`, `Lookup`, `Generate`, `utf8_in`, the `espeak_*` and `ucd_*` API): none can clash with
  another library in the app. `vendor.sh` lists them from the compiled units and checks that none is left unprefixed.
- The data: `vendor.sh` builds eSpeak NG's command-line program from the same sources for the Mac and runs what
  `cmake/data.cmake` runs (`--compile-intonations`, `--compile-phonemes`, then `--compile=en` with `en_rules`,
  `en_list` and `en_emoji`), then checks the result against the wheel's sums.

## Warnings

Silenced in `units/third_party_warnings.h` after review; the only one Xcode's default warning set (and SwiftPM's) raises:

- `-Wshorten-64-to-32` (106): `strlen` results and pointer differences stored in `int`, all of strings that live in
  eSpeak's fixed buffers (a clause, a word, a voice or file name: at most a few thousand bytes), far below 2^31.

`fasih_espeak.c` is compiled with no warning silenced.

## The API (`include/fasih_espeak.h`)

- `int fasih_espeak_init(const char *data_path)`: starts eSpeak with its espeak-ng-data folder (or the folder holding
  one), once per process; 1 when ready. What `espeak_Initialize(AUDIO_OUTPUT_SYNCHRONOUS, 0, path, 0)` does, except
  that a refused data folder returns 0 instead of `exit(1)`, and a path without eSpeak's data is never given to it.
- `char *fasih_espeak_ipa(const char *utf8, const char *voice)`: the neural host's `phonemes()`, on one text, with the
  voice set by `espeak_SetVoiceByName` (only when it differs from the last one; NULL or "" is "en-us"). The caller
  frees the result with `free()`. NULL when eSpeak has not started, the voice is unknown or memory runs out.
- Each text starts as a fresh eSpeak reads it: `fasih_espeak_ipa` calls eSpeak's own start-of-text reset
  (`InitText(0)`, translate.c, which `espeak_Synth` calls and `espeak_TextToPhonemes` does not) before the loop. A
  stock eSpeak, upstream's long-running host included, carries a character it read ahead at the end of one text into
  the next: after `"Goodbye!"` the next text starts with that quote, and "Mr. and" or "😀 smile" lose or change a
  word; 2 of 400 random texts read one after another changed so. Upstream's texts come one by one in order; here they
  come from any thread and between voices, and each must have one result: the one a stock eSpeak NG gives for that
  text in a run of its own (the tests check this for every pair of their texts, and 400 random texts gave the same).
- Other differences from the neural host, none of which changes a result: when `espeak_TextToPhonemes` returns NULL
  (it could not decode the rest and did not move) the loop stops where the host's `continue` would never end; and
  `espeak_ng_Initialize` sets the process's `LC_CTYPE` (`setlocale`) to a UTF-8 locale, which `fasih_espeak_init` puts
  back, as eSpeak built with its compat headers does not use it (the tests compare with a stock eSpeak NG left in that
  locale, with Latin-1 letters, symbols and a no-break space in the texts).

## Using it

- Thread-safe: eSpeak NG keeps its state in globals (the voice, the translator, the buffer `espeak_TextToPhonemes`
  returns), so every call holds one lock; calls from several threads take turns. The result of a text does not depend
  on what was read before it (above).
- Starting reads the data into memory: measured on a Mac, 0.5 ms to start and 0.6 to 1.1 ms more for the first call
  (loading `en_dict` for the voice), +1.2 MB of the process's footprint in all. A 414-character text (3 sentences)
  takes 0.4 ms in a release build.
- Code size (Release, arm64 iOS, dead-stripped): about 325 KB, of which 132 KB of code and 94 KB of constant tables
  (mostly ucd-tools' character tables).
- In the shipped code nothing starts a process or exits: no `system`, `popen`, `fork` or MBROLA; `espeak_Initialize`
  (the one `exit` call) is not used and is dead-stripped.
