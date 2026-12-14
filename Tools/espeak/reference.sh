#!/bin/bash
# Prints the IPA a stock eSpeak NG 1.52.0 gives for each line of stdin, through upstream Fasih 2.2's calls
# (ipa_reference.c): the expected values of Tests/FasihESpeakTests come from it.
# usage: Tools/espeak/reference.sh [VOICE] < texts   (one text per line; "\n" stands for a line break, "\\" for "\")
#   VOICE: an eSpeak voice, en-us by default.
#   ESPEAK_ARCHIVE: espeak-ng-1.52.0.tar.gz already downloaded (else it is downloaded; Sources/CESpeakNG/vendor.sh pins it).
#   ESPEAK_REFERENCE_DATA: an espeak-ng-data folder to use instead of the build's own, e.g. the one of upstream's
#   espeakng_loader 0.2.4 wheel (fasihVoices.py), whose English files the build's own equal byte for byte.
# eSpeak NG is built once into .build-espeak-reference/ by its own CMake with its default options (Klatt, speech-player,
# sonic, which CMake fetches from GitHub, async), and its data with all languages, as espeakng_loader's CI builds it;
# only its path buffers are larger.
# Needs cmake, git and Xcode.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
VOICE=${1:-en-us}
VERSION=1.52.0
URL=https://github.com/espeak-ng/espeak-ng/archive/refs/tags/$VERSION.tar.gz
SHA256=bb4338102ff3b49a81423da8a1a158b420124b055b60fa76cfb4b18677130a23
OUT=$ROOT/.build-espeak-reference
SRC=$OUT/espeak-ng-$VERSION
TOOL=$OUT/ipa_reference

if [ ! -x "$TOOL" ]; then
  mkdir -p "$OUT"
  ARCHIVE=${ESPEAK_ARCHIVE:-$OUT/espeak-ng-$VERSION.tar.gz}
  [ -f "$ARCHIVE" ] || curl -fsSL -o "$ARCHIVE" "$URL"
  echo "$SHA256  $ARCHIVE" | shasum -a 256 -c - >/dev/null || { echo "reference.sh: $ARCHIVE is not eSpeak NG $VERSION" >&2; exit 1; }
  rm -rf "$SRC"; tar -xzf "$ARCHIVE" -C "$OUT"
  # N_PATH_HOME: eSpeak's path buffers (160 bytes by default) must hold this folder's long paths while it compiles its data
  cmake -S "$SRC" -B "$SRC/build" -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_FLAGS=-DN_PATH_HOME=1024 >"$OUT/cmake.log" 2>&1
  cmake --build "$SRC/build" -j 8 --target espeak-ng-bin data >>"$OUT/cmake.log" 2>&1
  B=$SRC/build/src
  xcrun clang -O2 -I"$SRC/src/include" "$ROOT/Tools/espeak/ipa_reference.c" "$B/libespeak-ng/libespeak-ng.a" \
    "$B/ucd-tools/libucd.a" "$B/speechPlayer/libspeechPlayer.a" -lc++ -o "$TOOL"
fi
"$TOOL" "${ESPEAK_REFERENCE_DATA:-$SRC/build/espeak-ng-data}" "$VOICE"
