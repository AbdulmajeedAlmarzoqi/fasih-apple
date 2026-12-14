# CShine

shine, the fixed-point MP3 encoder by Gabriel Bouvigne, Pete Everett, Romain Beauxis and contributors
(https://github.com/toots/shine), at release **4.0.0** (tag `4.0.0`, commit
`85b0578207e21fc2c35ee4b7128573d3eec98ada`, 2026-11-29). Convert to Audio writes MP3 files with it, as Fasih 2.2
for NVDA does (`addon_src/audio/src/fasih_audio.c`).

- `src/`: the library's sources (`src/lib` of the release, the files its `Makefile.am` builds), unchanged.
- `include/shine.h`: the library's public header, unchanged, with a module map for Swift.
- `COPYING`: shine's licence, the GNU Library General Public License, version 2 or (at the user's option) any later
  version, as the project's README states.
- Left out: the `shineenc` program, the 3.x compatibility header (`layer3.h`), the tests, the JavaScript build and
  the tools.

`vendor.sh` re-creates this folder from a shine clone: `Sources/CShine/vendor.sh ../shine` (from `FasihApple/`).

## Differences from Fasih for NVDA

Fasih 2.2 builds shine from commit `1fbbe00843feece1166cc06b6599b91c5401edfa`, three commits after 4.0.0 that change
only the build files, the README and a test: the library's sources are the same. It replaces the SIMD kernels with a
stub (`shine_kernels_stub.c`) because its Windows DLL cannot link the CPU check; clang on Apple platforms can, so the
arm64 NEON and x86-64 AVX2 kernels are built here as shine ships them (same output, bit for bit, as the plain C ones).
Fasih for NVDA passes quality 1, the default; so does Convert to Audio. It also writes shine's Info frame (the LAME
format), which Fasih for NVDA does not, so players know the exact length and skip the encoder delay.

## Licence

Fasih is GPL-3.0, and its source, this folder included, is public: anyone can rebuild the app with a changed shine,
which is what the LGPL asks of a library linked statically.
