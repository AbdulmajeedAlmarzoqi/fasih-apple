# CRHVoice

Fasih's speech engine: RHVoice with Fasih's WORLD vocoder patch and, from Fasih 2.0, its unit-selection engine
for premium voices, built as a static C/C++ target with no audio output, no network code and no compiled-in data
or config paths. Swift code does `import CRHVoice` and uses RHVoice's C API (`include/RHVoice.h`); a premium voice
is an ordinary RHVoice voice behind it.

Everything here except this file and `port/` is produced by `vendor.sh`:

```
Sources/CRHVoice/vendor.sh ../upstream/RHVoice ../upstream/Fasih   # from FasihApple/
```

## Where each part comes from

| Path | Source |
|---|---|
| `rhvoice/src/core`, `rhvoice/src/include/core`, `rhvoice/src/hts_engine`, `rhvoice/src/lib/lib.cpp`, `include/RHVoice.h`, `include/RHVoice_common.h` | [RHVoice](https://github.com/RHVoice/RHVoice) at `60c82fb0aedb8daedbd8f2496c73aefc0740d4c2` (the commit in Fasih's `engine/RHVOICE_BASE_COMMIT`; version string 1.19.2), with Fasih's patch applied |
| `rhvoice/src/core/world` | WORLD (Masanori Morise, BSD: `LICENSE-WORLD.txt`) from Fasih's `engine/world`, placed in `src/core/world` as Fasih's BUILD-NOTES.md says |
| `rhvoice/src/third-party/utf8`, `rhvoice/src/third-party/rapidxml` | utfcpp and RapidXml (Boost Software License / MIT) from the same RHVoice commit |
| `boost/boost` | The 440 Boost 1.79 headers the engine includes (only `boost/algorithm/string.hpp`, from `voice.cpp`, and what it pulls in), from RHVoice's boost submodules at the commits that RHVoice commit records. Boost Software License: `boost/LICENSE_1_0.txt` |
| `rhvoice/patches/rhvoice-world-vocoder.patch`, `rhvoice/patches/rhvoice-skip-bad-words.patch`, `rhvoice/patches/rhvoice-bilingual.patch`, `rhvoice/patches/rhvoice-question-intonation.patch` | Fasih 2.1 ([riadassoum/Fasih](https://github.com/riadassoum/Fasih) at `f7e3888`, GPL-3.0: `LICENSE-Fasih-GPL-3.0.txt`), applied in `unit/build_engine.sh`'s order and kept for reference |
| `rhvoice/src/core/us_core.cpp`, `us_engine_impl.cpp`, `rhvoice/src/include/core/us_*.hpp` | Fasih 2.1's unit-selection engine (`unit/src`, Riad Assoum, GPL-2.0-or-later), placed as Fasih's `unit/build_engine.sh` places it |
| `rhvoice/src/core/miniz` | miniz (MIT) from Fasih's `unit/src/miniz` |
| `rhvoice/src/third-party/sonic` | sonic (Bill Cox, Apache-2.0: `COPYING`) at RHVoice's submodule commit `ba331411f17702e01f6c2d7016eefebaa695871f`; it changes premium voices' rate and pitch |
| `rhvoice/patches/fasih-apple-msd-bounds.patch` | This project's fix to `src/hts_engine/HTS_pstream.c`, applied after Fasih's patches (see below) |
| `rhvoice/patches/fasih-apple-unit-pool.patch` | This project's copy of `unit/build_engine.sh`'s edit of `hts_engine_pool.hpp`: a voice folder with `units.bin` gets the unit-selection engine |
| `rhvoice/patches/fasih-apple-compact-fst.patch` | This project's compact storage of the languages' FSTs, applied last (see below) |
| `port/us_vocoder_none.cpp` | This project's stand-in for Fasih's `us_vocoder.cpp` (see below) |
| `rhvoice/patches/fasih-apple-mapped-units.patch`, `port/FasihUnits.cpp`, `port/FasihUnits.h` | This project's mapped unit table for premium voices, applied to the unit-selection engine once placed (see below) |
| `port/FasihLabels.cpp`, `port/FasihLabels.h` | The voice trainer's labeller: RHVoice's `src/utils/make-hts-labels.cpp` (Olga Yakovleva, GPL-2.0-or-later) in the engine, the same labels without its command line (`fasih_labels_write`) |
| `port/FasihUsage.cpp`, `port/FasihUsage.h` | The voice trainer's pruning statistics: Fasih's `unit/src/us_usage.cpp` (`fasih-us-usage`) as `fasih_units_usage`, the sentences in parallel |
| `rhvoice/patches/fasih-apple-mgc-capture.patch`, `port/FasihCapture.h` | This project's callback for the spectrum the engine generates (`fasih_mgc_capture`, per thread), for the voice trainer's modulation-spectrum postfilter; the original trainer has the engine write it to the file `RHVOICE_DUMP_MGC` names, for the whole process |

Premium voices' recordings are Opus packets, decoded by libopus 1.5.2 (`Sources/COpus`, built with
`FASIH_US_OPUS`).

The patches applied cleanly (`git apply`) to the base commit. It adds the WORLD vocoder (used when a voice's
`FULLCONTEXT_FORMAT` contains `WORLD`; `WORLD1` also softens the lows of unvoiced frames), the modulation-spectrum
postfilter (read from `ms_gain.txt` next to `voice.data`), `ext_<property>` phoneme features for data-only languages,
and two tclap fixes (tclap is not vendored: only RHVoice's command-line tools use it).

## What differs from a plain RHVoice build

- `rhvoice-skip-bad-words.patch` (Fasih 2.0): a word the voice cannot tokenize, pronounce or syllabify is left out
  instead of silencing its whole sentence, and an invalid question pattern keeps the default sentence type.
- `rhvoice-bilingual.patch` (Fasih 2.1): a data-only language whose folder holds `en/cmulex.fst` (and `cmulex.lts`,
  `lseq.fst`) reads words in Latin letters with that English dictionary, giving English phones prefixed with `e`, so
  a bilingual voice (language ArabicEnglish) reads Arabic and English in one breath.
- `rhvoice-question-intonation.patch` (Fasih 2.1): a voice without a pitch key still gets its language's pitch edits
  (`pitch-mod.dt`: a rise at the end of a question), around each utterance's own mean pitch.
- Premium voices: `fasih-apple-unit-pool.patch` wires Fasih's unit-selection engine into RHVoice's engine pool.
  Its optional neural smoothing (`us_vocoder.cpp`) loads ONNX Runtime and a Vocos model at run time, which an app
  must not do, and no published voice uses it (`vocoder 0`, no `mel.bin`): `port/us_vocoder_none.cpp` stands in,
  so the engine speaks the recordings themselves, as Fasih does without its vocoder.
- `fasih-apple-mapped-units.patch` (premium voices): the unit-selection engine read `units.bin` into memory and built
  from it, at every load, the unit table (120 bytes a unit), its candidate indexes with a copy of each unit's context,
  the pitch marks (16 bits a mark in `marks.bin`, 32 in memory) and the recordings' packet offsets. For Bassam Premium
  (1,048,626 units, 13.7 hours) that was about 225 MB written in the speech extension, whose iOS limit is about 375 MB:
  the system ended it at that limit, or under memory pressure. The app now writes all of it once, at install, to
  `units.map` beside the voice (`fasih_units_write_map`, port/FasihUnits.h; `UnitTable.writeMap`), in the device's
  layout and aligned, and the engine maps it read-only (`voice::load_map`) when its stamp (the sizes and times of
  `units.bin`, `marks.bin`, `audio.opa`, `avoid.txt` and the voice's text files, and the table's layout) matches;
  otherwise it builds them in memory as before. The indexes are now flat (sorted keys, each list in its own order,
  its contexts beside it), in memory or mapped alike, so the units chosen are the same: the audio of the test texts is
  identical sample for sample (`PremiumMemoryTests`). Measured on macOS with Bassam Premium: the voice loads in
  0.01 s instead of 0.16, and the process uses 64 MB after speaking instead of 284. Mapped pages are clean memory,
  which the system does not count against the extension and can take back, and which the extension's processes
  (VoiceOver's, Read & Speak's) share. The file is about 190 MB for that voice; saved voice packs leave it out. The
  patch also unmaps an Opus voice's recordings when the voice is released (they stayed mapped).
- `fasih-apple-compact-fst.patch`: RHVoice kept every state of a language's FSTs as an object with a vector of its own
  arcs, so a dictionary took about twice its file's size in memory. Fasih 2.1's English dictionary (`cmulex.fst`,
  1.8 → 14 MB) and French one (`g2p.fst`, 31 → 75 MB) would have added about 105 MB to the speech extension. Each part
  now keeps all its arcs in one array and an index of where each state's arcs start (its top bit marks a final state),
  read in blocks: the same lookups and the same sound (the audio of the test texts is identical sample for sample),
  with less memory than the files and a faster load. Measured on macOS: after English 52 MB instead of 94, after
  French 158 MB instead of 231; English loads in 0.20 s instead of 0.29, French in 0.8 s instead of 1.0.
  A file converted by `Tools/resources/fst_map.cpp` (prepare_resources.sh converts every language the app carries)
  is mapped instead of read (`fst::load_mapped`): the same arrays, in the device's byte order and aligned, so its
  pages are the file's, read when a lookup needs them, and do not count against the speech extension's memory
  limit (about 375 MB on iOS, which a premium voice, about 190 MB, and French together went past: the system ended
  the extension). Measured on macOS with the app's languages: after English 48 MB, after French 71 MB instead of
  158; French loads in 0.1 s. `MappedFSTTests` checks that they speak sample for sample as Fasih's own files.
- `fasih-apple-msd-bounds.patch`: when an utterance continues from a previous part, `HTS_PStreamSet_create` read
  the MSD flag of window frames before the first frame (or past the last) without checking the range, one byte
  outside the array. The byte was whatever lay there, and a process crashed (EXC_BAD_ACCESS) when the array
  began on a new page. Frames outside the range now count as boundaries, as in the branch below it.

- `rhvoice/src/core/config.h` and `rhvoice/src/include/core/config.h` are the `config.h.in` results: `CONFIG_PATH` and
  `DATA_PATH` are empty, `ENABLE_SONIC 0` (as in Fasih's Windows DLL and RHVoice's own default builds),
  `ENABLE_PKG 0` (no voice-download client, no curl), `VERSION` "1.19.2".
- `RHVoice.h` and `RHVoice_common.h` moved to `include/` with a `module.modulemap`, so the module exposes no C++ header.
- Not vendored: `src/audio` (playback), `src/pkg`, MAGE, CLDR, the command-line tools. sonic is compiled for the
  premium voices only: `ENABLE_SONIC` stays 0, so compact voices' rate is set as before (Fasih 2.0's published engine
  has no sonic rate controller either).
- `units/` holds one file per compiled source. Each includes `units/third_party_warnings.h` and then the source file
  in `rhvoice/src`, so the warnings below are silenced for this target only, without `unsafeFlags`.
- Package.swift defines `_LIBCPP_ENABLE_CXX17_REMOVED_UNARY_BINARY_FUNCTION` (RHVoice derives from
  `std::unary_function`/`std::binary_function`, removed in C++17) and `_LIBCPP_DISABLE_DEPRECATION_WARNINGS`.

No vendored source file is edited.

## Warnings

Silenced in `units/third_party_warnings.h` after review; none is a problem for these builds:

- `-Wshorten-64-to-32` (94): counts, lengths and sample rates stored in `int`/`unsigned`, all far below 2^31.
- `-Wtautological-compare`: `is_msd[j] != is_msd[j]` in `HTS_model.c` (upstream hts_engine), only reached when one
  engine loads several voice files; RHVoice loads one.
- `-Wincompatible-pointer-types-discards-qualifiers`: `HTS_fwrite_little_endian`, big-endian path only.
- `-Wlogical-op-parentheses`: `userdict.cpp`, the grouping is the intended one.
- `-Wnull-character`: a NUL byte at the end of `hts_labeller.cpp`.
- `-Wdeprecated-declarations`, `-Wdeprecated-builtins`: `sprintf` and `__has_trivial_copy` in Boost 1.79.

## Using it

- `RHVoice_init_params.config_path` must be a non-empty path (it may not exist): with no compiled-in path,
  NULL or "" makes `RHVoice_new_tts_engine` return NULL. RHVoice only reads `RHVoice.conf` and `dicts/<Language>/` there.
- Give either `data_path` (a directory with `languages/` and `voices/`) or `resource_paths` (NULL-terminated; each a
  language directory with `language.info` or a voice directory with `voice.info`, anywhere, read-only is fine), or both.
- A voice directory holds `voice.info`, `voice.params` (`beta`, `gain`, `rate`, ...) and `24000/` with `voice.data`,
  `bpf.txt` and, for the modulation postfilter, `ms_gain.txt`.
- `RHVoice_speak` is synchronous: every callback runs on the calling thread before it returns. Returning 0 from
  `play_speech` stops synthesis at once (RHVoice_speak still returns 1; `done` is not called).
- The environment variables `RHVOICE_DATA_PATH`/`RHVOICE_CONFIG_PATH` replace NULL paths, and `RHVOICE_DUMP_MGC`
  (Fasih's debugging aid) appends spectra to the file it names; none is set in an app.

`Tests/CRHVoiceTests` lays out Fasih's release data and exercises all of this.
