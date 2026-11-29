# CBarq

Barq 3 (برق), PlanetBlindTech's Arabic tashkeel engine, written by Shamseddin of
PlanetBlindTech (GNU GPL v3 or later), from its repository
https://github.com/PlanetBlindTech/barq (commit 03c5cea, "Initial release", November 28, 2026).
It is the Barq that Fasih 2.0 ships (`third_party/tashkeel_engine` of
https://github.com/riadassoum/Fasih, tag v2.0), with the same engine and model.

- `src/diacritizer.cpp`, `src/c_api.cpp`, `internal/tashkeel/*`: unchanged copies of
  `cpp/src` and `cpp/include/tashkeel` (`neural_irab.hpp` is Barq 3's neural case-ending model).
  `cli.cpp` and `jni_bridge.cpp` are left out.
- `include/barq.h`: a copy of `tashkeel.h`, the C API Swift imports.
- The model (`models/barq.tash`, format v9, 7 MB compressed) is in `Resources/Models/barq.tash`.
  Barq 3's engine reads the older v8 model too; Barq 1's engine cannot read v9.

Fasih calls `tashkeel_set_restore_spelling(handle, 0)` so the engine only adds marks and
never changes letters; FasihText does the same.
