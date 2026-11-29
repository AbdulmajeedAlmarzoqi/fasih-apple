# COpus

libopus 1.5.2 (Xiph.Org Foundation and contributors, BSD 3-clause, see `COPYING`), the
version Fasih's premium voices are encoded and decoded with (`unit/build_engine.sh` of
https://github.com/riadassoum/Fasih). A premium voice keeps its recordings as Opus packets
(CELT, 24 kHz, mono), which the unit-selection engine in CRHVoice decodes as it speaks.

- `celt/`, `silk/`, `src/`, `include/`: the float build's sources as Opus's own source lists give
  them (`celt_sources.mk`, `silk_sources.mk`, `opus_sources.mk`), unchanged, with the headers of
  those folders. Left out: the neural features (DRED, OSCE, deep PLC, `dnn/`), the hand-written
  SIMD code, demos and tests.
- Built with `OPUS_BUILD`, `VAR_ARRAYS`, `HAVE_LRINT` and `HAVE_LRINTF` (`Package.swift`), as
  Opus's CMake and Meson builds configure a float build.
- `vendor.sh` re-creates this folder from an Opus clone: `Sources/COpus/vendor.sh ../opus`
  (tag v1.5.2, commit ddbe48383984d56acd9e1ab6a090c54ca6b735a6).
