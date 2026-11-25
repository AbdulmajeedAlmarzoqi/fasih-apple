# CBarq

Barq (برق), PlanetBlindTech's Arabic tashkeel engine, written by Shamseddin of
PlanetBlindTech (GNU GPL v3 or later), as shipped in Fasih 1.3.1
(`third_party/tashkeel_engine` of https://github.com/riadassoum/Fasih, commit 189563d).

- `src/diacritizer.cpp`, `src/c_api.cpp`, `internal/tashkeel/*`: unchanged copies of
  `cpp/src` and `cpp/include/tashkeel`.
- `include/barq.h`: a copy of `tashkeel.h`, the C API Swift imports.
- The model (`tashkeel_engine.tash`, Shamseddin's `barq.tash`) is in `Resources/Models/barq.tash`.

Fasih calls `tashkeel_set_restore_spelling(handle, 0)` so the engine only adds marks and
never changes letters; FasihText does the same.
