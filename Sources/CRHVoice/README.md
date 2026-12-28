# CRHVoice

Fasih's speech engine: RHVoice with Fasih's engine patches (the WORLD vocoder and the rest, at Fasih 3.2) and, from
Fasih 2.0, its unit-selection engine for premium voices, built as a static C/C++ target with no audio output, no network code and no compiled-in data
or config paths. Swift code does `import CRHVoice` and uses RHVoice's C API (`include/RHVoice.h`); a premium voice
is an ordinary RHVoice voice behind it.

Everything here except this file and `port/` is produced by `vendor.sh`:

```
Sources/CRHVoice/vendor.sh ../upstream/RHVoice ../upstream/Fasih   # from FasihApple/
```

## Where each part comes from

| Path | Source |
|---|---|
| `rhvoice/src/core`, `rhvoice/src/include/core`, `rhvoice/src/hts_engine`, `rhvoice/src/lib/lib.cpp`, `include/RHVoice.h`, `include/RHVoice_common.h` | [RHVoice](https://github.com/RHVoice/RHVoice) at `60c82fb0aedb8daedbd8f2496c73aefc0740d4c2` (the commit in Fasih's `engine/RHVOICE_BASE_COMMIT`; version string 1.19.2), with Fasih's patches applied |
| `rhvoice/src/core/world` | WORLD (Masanori Morise, BSD: `LICENSE-WORLD.txt`) from Fasih's `engine/world`, placed in `src/core/world` as Fasih's BUILD-NOTES.md says |
| `rhvoice/src/third-party/utf8`, `rhvoice/src/third-party/rapidxml` | utfcpp and RapidXml (Boost Software License / MIT) from the same RHVoice commit |
| `boost/boost` | The 440 Boost 1.79 headers the engine includes (only `boost/algorithm/string.hpp`, from `voice.cpp`, and what it pulls in), from RHVoice's boost submodules at the commits that RHVoice commit records. Boost Software License: `boost/LICENSE_1_0.txt` |
| `rhvoice/patches/rhvoice-*.patch` | [riadassoum/Fasih](https://github.com/riadassoum/Fasih) 3.2 at `05e45a5`, GPL-3.0 (`LICENSE-Fasih-GPL-3.0.txt`). Applied in the order of `unit/build_engine.sh`. The vendor script checks this order. |
| `rhvoice/src/core/us_core.cpp`, `us_engine_impl.cpp`, `rhvoice/src/include/core/us_*.hpp` | Fasih 3.2's unit-selection engine (`unit/src` at `05e45a5`, Riad Assoum, GPL-2.0-or-later), placed as Fasih's `unit/build_engine.sh` places it |
| `rhvoice/patches/fasih-apple-accelerate.patch` | WORLD's vector math on Apple silicon using Accelerate. Intel uses Fasih's SSE2 implementation. |
| `rhvoice/src/core/miniz` | miniz (MIT) from Fasih's `unit/src/miniz` |
| `rhvoice/src/third-party/sonic` | sonic (Bill Cox, Apache-2.0: `COPYING`) at RHVoice's submodule commit `ba331411f17702e01f6c2d7016eefebaa695871f`; it changes premium voices' rate and pitch |
| `rhvoice/patches/fasih-apple-msd-bounds.patch` | This project's fix to `src/hts_engine/HTS_pstream.c`, applied after Fasih's patches (see below) |
| `rhvoice/patches/fasih-apple-unit-pool.patch` | This project's copy of `unit/build_engine.sh`'s edit of `hts_engine_pool.hpp`: a voice folder with `units.bin` gets the unit-selection engine |
| `rhvoice/patches/fasih-apple-compact-fst.patch` | This project's compact storage of the languages' FSTs, applied last (see below) |
| `port/us_vocoder_none.cpp` | This project's stand-in for Fasih's `us_vocoder.cpp` (see below) |
| `rhvoice/patches/fasih-apple-mapped-units.patch`, `port/FasihUnits.cpp`, `port/FasihUnits.h` | This project's mapped unit table for premium voices, applied to the unit-selection engine once placed (see below) |
| `rhvoice/patches/fasih-apple-join-net.patch` | This project's mapped join network, never learned by the engine, applied after the mapped unit table (see below) |
| `rhvoice/patches/fasih-apple-kept-candidates.patch` | This project's trim of each sound's kept candidates, applied after the join network (see below) |
| `rhvoice/patches/fasih-apple-pausal-h-cut.patch` | This project's test switch for 2.23's pausal h, applied last (see below) |
| `port/FasihLearn.cpp`, `port/FasihLearn.h` | The join network's learner: Fasih's `unit/src/us_learn.cpp` (`fasih-us-learn`) as `fasih_join_net_learn` (progress as the time goes, cancel), `fasih_join_net_valid` and `fasih_join_net_valid_file`, and the files' version (`FASIH_JOIN_NET_VERSION`); the learning is the engine's own `join_net::build` |
| `port/FasihLabels.cpp`, `port/FasihLabels.h` | The voice trainer's labeller: RHVoice's `src/utils/make-hts-labels.cpp` (Olga Yakovleva, GPL-2.0-or-later) in the engine, the same labels without its command line (`fasih_labels_write`) |
| `port/FasihUsage.cpp`, `port/FasihUsage.h` | The voice trainer's pruning statistics: Fasih's `unit/src/us_usage.cpp` (`fasih-us-usage`) as `fasih_units_usage`, the sentences in parallel |
| `rhvoice/patches/fasih-apple-mgc-capture.patch`, `port/FasihCapture.h` | This project's callback for the spectrum the engine generates (`fasih_mgc_capture`, per thread), for the voice trainer's modulation-spectrum postfilter; the original trainer has the engine write it to the file `RHVOICE_DUMP_MGC` names, for the whole process |
| `rhvoice/patches/fasih-apple-shared-english.patch` | This project's reading of the English language's dictionary by a bilingual language that carries none of its own (see below) |

Premium voices' recordings are Opus packets, decoded by libopus 1.5.2 (`Sources/COpus`, built with
`FASIH_US_OPUS`).

Fasih's twelve patches apply cleanly (`git apply`) to the base commit, in this order, and this project's five after
them:

- `rhvoice-portability.patch`: two tclap copy constructors newer compilers refuse (tclap is not vendored: only
  RHVoice's command-line tools use it).
- `rhvoice-world-vocoder.patch`: the WORLD vocoder (used when a voice's `FULLCONTEXT_FORMAT` contains `WORLD`;
  `WORLD1` also softens the lows of unvoiced frames) and the modulation-spectrum postfilter (read from `ms_gain.txt`
  next to `voice.data`). 2.2: a damaged `ms_gain.txt` is left out whole, and no block of WORLD's ring is lost.
- `rhvoice-language-features.patch` (2.2, split out of the vocoder patch): `ext_<property>` phoneme features for
  data-only languages.
- `rhvoice-skip-bad-words.patch`, `rhvoice-bilingual.patch`, `rhvoice-question-intonation.patch`: below.
- `rhvoice-compounds.patch` (2.2): a data-only language with `compound.txt` (Fasih's German and Norwegian) cuts an
  unknown word into words of its lexicon. None of the app's languages has the file: nothing changes for them.
- `rhvoice-fast-vocoder.patch` (2.23, `054f691`): the WORLD vocoder sums a frame's envelope over many frequencies at
  once (each still adds its terms in the same order), and makes its cosine table, the turn-down of unvoiced lows, each
  aperiodicity band's dB and the modulation postfilter's FFT twiddles once instead of again in every frame or block:
  the same sound, sample for sample (`EngineDigestTests`, `VocoderBenchTests`). Measured on macOS (`VocoderBenchTests`,
  with the next patch): Aseel and Riad speak in 0.79 of the time (Aseel 405 ms instead of 510 for three long texts),
  Elise in 0.82.
- `rhvoice-fast-labels.patch` (2.23, `bf60fdb`): a sound's label is written straight into a string (a feature's text
  as it is, its number with `std::to_string`, which the classic locale writes the same way) instead of every value
  through a stream. The same labels: the engine's, and the voice trainer's (`port/FasihLabels.cpp`), which are byte for
  byte its reference's (`ReferenceTests`).
- `rhvoice-release-voice.patch` frees a loaded voice between messages. The speech engine keeps the active pair warm
  and releases older voices after a minute of inactivity.
- `rhvoice-top-speed.patch` raises RHVoice's upper speed limit to 10× so the secondary voice can be twice as fast
  as a main voice already at 5×.
- `rhvoice-quick-vocoder.patch` reuses the postfilter's settings, transforms pairs of coefficients together and skips
  work during initial silence. The matching WORLD sources use vector operations. On Apple silicon,
  `fasih-apple-accelerate.patch` uses vForce for exp, log, sine and cosine in double precision.

## What differs from a plain RHVoice build

- `rhvoice-skip-bad-words.patch` (Fasih 2.0): a word the voice cannot tokenize, pronounce or syllabify is left out
  instead of silencing its whole sentence, and an invalid question pattern keeps the default sentence type. 2.2: a
  sentence of punctuation only (a message starting with ":" or "...") is left out instead of ending the message, and
  a word `post_g2p` rewrites into one the syllable rules refuse is left out too.
- `rhvoice-bilingual.patch` (Fasih 2.1): a data-only language whose folder holds `en/cmulex.fst` (and `cmulex.lts`,
  `lseq.fst`) reads words in Latin letters with that English dictionary, giving English phones prefixed with `e`, so
  a bilingual voice (language ArabicEnglish) reads Arabic and English in one breath. 2.2: accented Latin letters (café)
  and typographic apostrophes count as Latin, accents are looked up as their base letters, and a word the English
  dictionary gives nothing for is read with the language's own rules. 2.22: a vowel the dictionary gives secondary
  stress (friday: f r ay1 d ey2) is read with stress 1, which the language knows; such a word was left out, so the
  bilingual voices said no weekday.
- `rhvoice-question-intonation.patch` (Fasih 2.1): a voice without a pitch key still gets its language's pitch edits
  (`pitch-mod.dt`: a rise at the end of a question), around each utterance's own mean pitch.
- Premium voices: `fasih-apple-unit-pool.patch` wires Fasih's unit-selection engine into RHVoice's engine pool.
  Its optional neural smoothing (`us_vocoder.cpp`) loads ONNX Runtime and a Vocos model at run time, which an app
  must not do, and no published voice uses it (`vocoder 0`, no `mel.bin`): `port/us_vocoder_none.cpp` stands in,
  so the engine speaks the recordings themselves, as Fasih does without its vocoder.
- Fasih 2.2's unit-selection engine (unit/src at `bd87202`; Fasih's CHANGELOG has the details): a damaged or
  incomplete voice is refused when it loads (`units.bin`, `audio.opa`, `mel.bin`, `models.bin` and `weights.txt`
  are checked; RHVoice_speak returns 0, where the engine read past the files before), and every file mapping is
  owned (`mapped_file`); one rule for "plays straight on" (same recording, end = start) in the search, the joins and
  the streaming; a phone the voice has no recording of is read with the closest one in `phonesim.txt`; fades only on
  the foreign side of a join, and the last 10 ms of each streamed piece held back until the next piece shows whether
  it carries straight on; pitch by PSOLA, period by period (grains of exactly one period on each side), which keeps
  the speaker's timbre (sonic then changes only the speed), with a rise or fall at the end of a phrase
  (`plan_pitch`); and the join network (below). The pitch network of 696b099 was removed again in 0a43f75.
  Fasih 2.21 and 2.22 (`d849ae6`): the pieces of a phrase after its first grow step by step (about twice the one
  before, 12 to 40 half-phones) and the first piece looks 4 half-phones past its end instead of 10, so the first sound
  of a long sentence comes as soon as with a compact voice (the units chosen then differ a little, as Fasih's do);
  the engine times its own pieces and starts the sound only once what is ready covers the next piece's time, with a
  margin, so a slower device waits a moment at the start instead of stopping after the first syllables (the samples
  are the same); and a voice network's search tries the unit that carries straight on first, stops once a path plus a
  join's base costs more than the best found, works out a prediction only for the units the search reaches, with the
  part that depends on the next sound computed once per sound and tanh as a ratio of polynomials (the same units are
  chosen). Measured on macOS with Khaled Premium and the test texts of `PremiumLatencyTests`: the same audio, sample
  for sample, with only the last two changes; a sentence with its network on is chosen in 151 ms instead of 195.
  Fasih 2.23 (`34274c1`): the name of God's heavy lam has no phone of its own, so in a text's "l l aa h" after a or u
  the lam and long a are chosen only among the voice's own recordings of the name (a recorded "l l aa h" after a or
  u), never from another word's thin lam (al-, li-llah). Measured with Khaled Premium (458 recordings of the name) and
  `PremiumLatencyTests`: only the text with the name sounds different; the others are the same, sample for sample, and
  the first sound comes as soon as before.
  Fasih 2.23 as it is now (`bf60fdb`): a damaged voice is refused instead of read past its end (a version 3
  `units.bin` whose last unit shares its edge with a next one it does not have, a version 1 `audio.opa` whose packet
  offsets fall or leave the file; `5de924d`); a recording of the name with a pruned piece is not one of the name's own,
  and when none of the name's pieces can be used at a sound, every lam and long a are weighed again instead of none,
  which made the voice read another phone (`3a25c2b`; with all of Khaled Premium's recordings of the name pruned by an
  `avoid.txt`, only the text with the name sounds different); on a piece of 16 sounds or more, stage 1 of the search
  (each sound's context scan, its acoustic cost for the best few hundred, the best few kept) is shared out among up to
  four threads (cores minus one; `FASIH_SELECT_THREADS` sets it), and the join smoothing's FFT keeps its twiddles
  (`7b53194`): the same units, and the same audio, with one thread or four; and the timings `FASIH_PROFILE` logs can
  go to the file `FASIH_PROFILE_FILE` names (`bf60fdb`; the app sets neither; 2.23 at `1cf0513` adds whether each voice's
  network was loaded, with its accuracies, or is not learned or out of date, and whether each piece used it). The
  threads are safe in the speech
  extension: the search runs on the engine's own queue, never on the audio unit's render thread, which only reads what
  is ready; they are started for a long piece and joined before its search, and only read what the voice has loaded.
  A sentence's short first piece stays on one thread, so the first sound comes as soon as before. Upstream's
  background learning thread, stopped when the engine closes (`5de924d`), is never started here (below). Measured on
  macOS with Khaled Premium and `PremiumLatencyTests`: the six texts, with and without the network, are made in 838 ms
  instead of 1026 (about 6% less with one thread: the twiddles alone), the first sound in 5 ms as before.
  Fasih 2.23 at `1cf0513` (`15d015c`, `b802ac8`): a pausal h (the ة or ه of a word said before a pause) whose unit comes
  from inside a word, where it is voiced and loud, dies away over the whole h (a fade of up to twice the unit's length)
  instead of the 10 ms cut that was heard as a hamza (نُقْطَأ); only such endings sound different (`Fasih223Tests`
  compares them with the old cut, `FASIH_PAUSAL_H_CUT=1`). A voice network learns four passes over the voice's joins,
  up to 3 million examples instead of 300,000, and its file is version 2: a network learned before (version 1) is not
  loaded, and the app says it is out of date until the voice learns it again (below). A learning thread still running
  when the library is unloaded is stopped and waited for (none is ever started here).
  Fasih 3.1 measures pitch again from the marks, smooths joins and trims breath at phrase endings. A lone letter
  keeps its recorded pace. Since 3.1.1 the upstream engine also leaves learning to the user.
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
  (VoiceOver's, Read & Speak's) share. The file is about 190 MB for that voice; saved voice packs leave it out.
  Revision 2 (Fasih 2.2): 2.2's constructor reads every unit to find the speaker's mean log F0 (`mean_lf0`, the
  centre of the join network's pitch inputs), and its join network's stamp of the table (`jnet::stamp`) reads every
  97th one, which in a mapped table is nearly every page of it (about 67 MB for Khaled Premium's 559,134 units, 120
  for Bassam's) at each load. Both are computed with the table in memory and kept in the map's header
  (`voice::join_stamp`, `table_stamp`), with the same values; a revision 1 map is not current, so the app writes the
  map again. The map is a `mapped_file`, as 2.2's other mappings are (2.2 now releases its own audio mapping too, which
  this patch did before). Measured on macOS with Khaled Premium, before and after 2.2: the voice loads in 0.006 s, adds
  1.0 MB of footprint and 38.8 MB of resident (clean) pages, and 11.7-11.8 MB of footprint after speaking, both times.
  2.23: the voice's recordings of the name of God (above) are found by reading every unit at the first sentence, and
  marked in a byte per unit (0.5 MB for Khaled Premium, 1 MB for Bassam, written in the speech extension). Here only
  the units the index files under the name's first lam (l, first half, after a or u) whose context bytes say that l
  and then aa follow are tested, each with upstream's own test, and the units found are kept as a sorted list (2,748
  ids, 11 KB, for Khaled Premium's 458 recordings of the name): the same units, so the same audio
  (`Fasih223Tests`; `FASIH_NAME_UNITS_SCAN=1` reads every unit as upstream does, and `FASIH_PROFILE` logs what was
  found). A voice without those context features is read whole, as upstream reads it.
  Revision 3 (Fasih 3.1.2) stores corrected edge pitches, shares adjacent edges and maps the remaining ones separately.
  It also maps the pruning flags and each recording's first mark followed by 16-bit distances. Earlier maps are rebuilt
  from the installed pack, without downloading it again.
- `fasih-apple-join-net.patch` (Fasih 2.2's Voice networks): a premium voice may learn a small network from its own
  recordings that adds to each join's cost how unlike the speaker the sound after the join goes. It is kept in
  `join.fasihnet` beside the voice (a 48-byte header: `FJN1`, version, unit and phone counts, a stamp of the unit
  table, scale and held-out accuracies; the predictor's weights and phone vectors as float32; then two float16 codes
  of 12 values per unit) and used while the file `join.on` is there (looked at every two seconds), as in Fasih's add-on.
  Both Fasih 3.1.2 and the Apple engine expand the half-precision codes only where used (`start_code`, `predict`).
  The Apple engine maps them read-only so they occupy no private memory. `JoinNetworkTests` compares this with
  upstream's in-memory arrays (`FASIH_JOIN_NET_FLOATS=1`). The corrected pitch measurements require version 3
  networks. Older networks stay unused until the user asks to learn again. The engine checks for the file every
  two seconds while enabled and loads it when available. The app
  learns it with `fasih_join_net_learn` (port/FasihLearn.h; `JoinNetwork.learn` in FasihKit), which runs Fasih's
  `join_net::build` unchanged: a fixed seed and number of steps, one thread, the same held-out test, the file written
  to `join.fasihnet.part` and renamed. The same build learns the same file every time; across builds the floats may
  round differently (the compiler may or may not fuse a multiply and an add): this engine's code built with `-O2`
  gives exactly the file of Fasih's own `fasih-us-learn` built the same way (2.23, Khaled Premium: 95.6% held out, the
  plain join cost 57.6%), while SwiftPM's and Xcode's release builds (`-Os`) learn a slightly different, equally valid
  one (95.2%; before 2.23, 91.0%). Measured on this project's Mac (Apple M5 Pro) with Khaled Premium, `-Os`: 84 s
  instead of 30 before 2.23 (measuring the units 20 s, learning 62 s instead of 9); `-O2`, 66 s. `build()` reports
  its stages (measuring to 60%, learning to 97%), which now take a quarter and three quarters of the time:
  `fasih_join_net_learn` reports the fraction as the time goes instead, each stage weighed by its work (the units
  measured and coded, the examples learned from, counted as `build()` counts them, at what each cost on that Mac),
  which only changes the pace of the fraction, not what is learned. Saved voice packs leave `join.fasihnet` and
  `join.on` out (`JoinNetwork.deviceFiles`).
- `fasih-apple-kept-candidates.patch` (Fasih 2.23's scoring on several cores): every sound's candidates are now kept
  until the search, and each list kept room for the sound's whole pool: about 2.6 MB more for a long piece of Khaled
  Premium (76 sounds), more for a larger voice, written in the speech extension. The list now takes only the 60 or so
  candidates kept (73 KB for that piece): the same candidates, in the same order.
- `fasih-apple-pausal-h-cut.patch` (Fasih 2.23's pausal h): `FASIH_PAUSAL_H_CUT=1` cuts a pausal h in 10 ms as the
  engine did before 2.23, read at each phrase end (as `FASIH_JOIN_SMOOTH` is), so a test can compare the two in one
  engine. The app never sets it.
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
- `fasih-apple-shared-english.patch` (Fasih 2.23): the bilingual language's English dictionary (`en/cmulex.fst` and
  `cmulex.lts`) is the English language's own, byte for byte. Fasih's add-on now carries it once and writes the
  bilingual copy the first time it starts; an app bundle cannot be written, so `prepare_resources.sh` leaves the copy
  out (about 14 MB, 5 MB of the download) and a bilingual language (one with an `en` folder) without one reads the
  English language's beside it (`../English`); other languages (French, British English) are not bilingual and read
  no English dictionary, as before. The same file, so the same sound (`MappedFSTTests`, `Fasih223Tests`), and when both languages are in
  use they share its pages.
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
