# CBarq

Barq (برق), PlanetBlindTech's Arabic tashkeel engine, written by Shamseddin of
PlanetBlindTech (GNU GPL v3 or later), in Shamseddin's release of December 2, 2026: the Barq
that Fasih 2.1 ships (`third_party/tashkeel_engine` of https://github.com/riadassoum/Fasih at
`f7e3888`, updated there in `177d06d`), with the same engine and model.

- `src/diacritizer.cpp`, `src/c_api.cpp`, `internal/tashkeel/*`: unchanged copies of
  `cpp/src` and `cpp/include/tashkeel` (`neural_irab.hpp` is the neural case-ending model,
  `tash_prefilter.hpp` the prefilter new in this release). `cli.cpp` and `jni_bridge.cpp` are left out.
- `include/barq.h`: a copy of `tashkeel.h`, the C API Swift imports, with the licence header and
  default symbol visibility on Apple platforms.
- The model (`models/tashkeel_engine.tash`, 5.5 MB compressed) is in `Resources/Models/barq.tash`.

Fasih calls `tashkeel_set_restore_spelling(handle, 0)` so the engine only adds marks and
never changes letters; FasihText does the same.
