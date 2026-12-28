#!/bin/bash
# Re-creates the vendored sources of the CRHVoice target (see README.md) from:
#   - an RHVoice clone with its boost submodules checked out (any commit; the base commit is exported),
#   - a Fasih clone (engine/RHVOICE_BASE_COMMIT, engine/rhvoice-*.patch, engine/world, unit/src).
# usage: Sources/CRHVoice/vendor.sh RHVOICE_REPO FASIH_REPO [WORK_DIR]
# Only include/, rhvoice/, boost/ and units/ in this directory are replaced. Needs git, Xcode (xcrun clang++).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
RHV=$(cd "${1:?RHVoice repository}" && pwd)
FASIH=$(cd "${2:?Fasih repository}" && pwd)
WORK=${3:-$HERE/../../.build-rhvoice-work}
mkdir -p "$WORK"; WORK=$(cd "$WORK" && pwd)
BASE=$(tr -d '[:space:]' < "$FASIH/engine/RHVOICE_BASE_COMMIT")
# Fasih's engine patches (through 3.2), in unit/build_engine.sh's order (each is made against the ones before it):
#   portability          tclap's copy constructors for newer compilers (tclap only serves RHVoice's tools)
#   world-vocoder        the WORLD vocoder and the modulation-spectrum postfilter
#   language-features    ext_<property> phoneme features for data-only languages
#   skip-bad-words       a word (or a sentence of punctuation) the language cannot read is left out
#   bilingual            Latin words read with the language's en/ dictionary (ArabicEnglish)
#   question-intonation  a voice without a pitch key still gets its language's question rise
#   compounds            compound.txt: unknown words cut into words of the lexicon (German, Norwegian)
#   fast-vocoder         (2.23) the WORLD vocoder's envelope vectorized, its tables and FFT twiddles made once
#   fast-labels          (2.23) a sound's label written straight into a string, not value by value through a stream
#   release-voice        (3.1.1) release an idle voice without rebuilding the engine
#   top-speed            (3.1.2) the secondary voice can reach twice the main voice's top speed
#   quick-vocoder        (3.1.2) faster first samples and level-preserving postfilter
ENGINE_PATCHES=(rhvoice-portability.patch rhvoice-world-vocoder.patch rhvoice-language-features.patch
                rhvoice-skip-bad-words.patch rhvoice-bilingual.patch rhvoice-question-intonation.patch
                rhvoice-compounds.patch rhvoice-fast-vocoder.patch rhvoice-fast-labels.patch
                rhvoice-release-voice.patch rhvoice-top-speed.patch rhvoice-quick-vocoder.patch)
UPSTREAM_ORDER=$(sed -n 's/^PATCHES="\(.*\)"$/\1/p' "$FASIH/unit/build_engine.sh")
if [ "$UPSTREAM_ORDER" != "${ENGINE_PATCHES[*]}" ]; then
  echo "unit/build_engine.sh applies \"$UPSTREAM_ORDER\", not \"${ENGINE_PATCHES[*]}\": update vendor.sh" >&2; exit 1
fi
# Fasih's premium voices: the unit-selection engine (unit/src), wired into RHVoice's engine pool
# the way unit/build_engine.sh does (fasih-apple-unit-pool.patch)
UNIT=$FASIH/unit/src
# this project's own patches (README.md), kept aside as step 5 replaces rhvoice/. Applied after Fasih's, in this order:
#   msd-bounds      a fix to src/hts_engine/HTS_pstream.c
#   unit-pool       a voice folder with units.bin gets the unit-selection engine
#   compact-fst     the languages' FSTs in less memory than their files, or mapped
#   mgc-capture     the generated spectrum to a callback, for the voice trainer
#   shared-english  a bilingual language without its own English dictionary reads the English language's
OWN_PATCHES=(fasih-apple-msd-bounds.patch fasih-apple-unit-pool.patch fasih-apple-compact-fst.patch
             fasih-apple-mgc-capture.patch fasih-apple-shared-english.patch)
# and to WORLD and the unit-selection engine once placed:
#   accelerate      WORLD's array math on Apple silicon (vForce)
#   mapped-units    the unit table, its indexes, pitch marks and packet offsets mapped from units.map
#   join-net        the join network mapped from join.fasihnet, and never learned in the speaking process
#   kept-candidates each sound's candidates, kept for the search, hold no more memory than they take
#   pausal-h-cut    FASIH_PAUSAL_H_CUT=1 cuts a pausal h in 10 ms as before 2.23 (for the tests that compare the two)
UNIT_PATCHES=(fasih-apple-accelerate.patch fasih-apple-mapped-units.patch fasih-apple-join-net.patch fasih-apple-kept-candidates.patch
              fasih-apple-pausal-h-cut.patch)
for p in "${OWN_PATCHES[@]}" "${UNIT_PATCHES[@]}"; do cp "$HERE/rhvoice/patches/$p" "$WORK/$p"; done
VERSION=1.19.2   # getVersionFromGit("RHVOICE" "1.19.2") in RHVoice's CMakeLists.txt at $BASE

# 1. RHVoice at the base commit, Fasih's patches, WORLD in src/core/world (BUILD-NOTES.md), this project's patches
SRC=$WORK/rhvoice-base
rm -rf "$SRC"; mkdir -p "$SRC"
git -C "$RHV" archive "$BASE" src/core src/hts_engine src/include src/lib src/third-party/utf8 \
  src/third-party/rapidxml src/third-party/tclap LICENSE.md LICENSE_APPLE_APP_STORE.md licenses/gpl-2.0.txt \
  licenses/gpl-3.0.txt doc/en/License.md | tar -x -C "$SRC"
(cd "$SRC" && git init -q && git add -A && git -c user.name=vendor -c user.email=vendor@localhost commit -qm base)
for p in "${ENGINE_PATCHES[@]}"; do
  (cd "$SRC" && git apply --whitespace=nowarn "$FASIH/engine/$p") || { echo "engine/$p does not apply" >&2; exit 1; }
done
for p in "${OWN_PATCHES[@]}"; do
  (cd "$SRC" && git apply "$WORK/$p") || { echo "$p does not apply" >&2; exit 1; }
done
mkdir -p "$SRC/src/core/world"; cp -R "$FASIH/engine/world/." "$SRC/src/core/world/"
# the unit-selection engine (no us_vocoder.cpp: its optional neural smoothing loads ONNX Runtime at run time;
# port/us_vocoder_none.cpp stands in for it; no us_learn.cpp: port/FasihLearn.cpp is its learner as a function),
# miniz, and sonic at the base commit's submodule
cp "$UNIT/us_core.hpp" "$UNIT/us_engine_impl.hpp" "$UNIT/us_vocoder.hpp" "$SRC/src/include/core/"
cp "$UNIT/us_core.cpp" "$UNIT/us_engine_impl.cpp" "$SRC/src/core/"
perl -pi -e 's|#include "us_core.hpp"|#include "core/us_core.hpp"|' "$SRC/src/core/us_core.cpp"
for p in "${UNIT_PATCHES[@]}"; do
  (cd "$SRC" && git apply "$WORK/$p") || { echo "$p does not apply" >&2; exit 1; }
done
mkdir -p "$SRC/src/core/miniz"; cp "$UNIT/miniz/miniz.c" "$UNIT/miniz/miniz.h" "$SRC/src/core/miniz/"
SONIC=$(git -C "$RHV" ls-tree "$BASE" external/libs/sonic | awk '{print $3}')
mkdir -p "$SRC/src/third-party/sonic"
git -C "$RHV/external/libs/sonic" archive "$SONIC" sonic.c sonic.h COPYING | tar -x -C "$SRC/src/third-party/sonic"

# 2. configure_file() results (src/core/config.h.in, src/include/core/config.h.in): no fixed paths,
#    no sonic (Fasih's Windows build has none), no package client (curl).
cat > "$SRC/src/core/config.h" <<'EOF'
#pragma once
/* Generated for CRHVoice from config.h.in: no compiled-in paths. RHVoice_init_params.config_path (and
   data_path or resource_paths) must be given at run time. */
const char CONFIG_PATH[] = "";
const char DATA_PATH[] = "";
EOF
cat > "$SRC/src/include/core/config.h" <<EOF
#pragma once
/* Generated for CRHVoice from config.h.in. */
#ifndef RHVOICE_GLOBAL_CONFIG_INCLUDED
#define RHVOICE_GLOBAL_CONFIG_INCLUDED
#define ENABLE_SONIC 0
#define ENABLE_PKG 0

const char VERSION[] = "$VERSION";
#endif
EOF

# 3. boost submodules at the commits recorded in the base commit
BOOST_FULL=$WORK/boost-full
rm -rf "$BOOST_FULL"; mkdir -p "$BOOST_FULL"
INC=()
while read -r mode type sha path; do
  [ "$type" = commit ] || continue
  lib=$(basename "$path"); mkdir -p "$BOOST_FULL/$lib"
  git -C "$RHV/$path" archive "$sha" include | tar -x -C "$BOOST_FULL/$lib"
  INC+=("-I$BOOST_FULL/$lib/include")
  if [ "$lib" = container ]; then BOOST_LICENSE=$(git -C "$RHV/$path" show "$sha:LICENSE_1_0.txt"); fi
done < <(git -C "$RHV" ls-tree "$BASE" external/libs/boost/libs/)

# 4. the boost headers the engine actually includes: union of the dependencies of every source file
#    on every Apple platform, in C++17 and C++20 (-M, not -MM: boost marks some headers as system headers)
S=$SRC/src
FLAGS=(-I"$S/include" -I"$S/hts_engine" -I"$S/core/world" -I"$S/third-party/utf8" -I"$S/third-party/rapidxml"
       -I"$S/third-party/sonic" -I"$HERE/../COpus/include" -DFASIH_US_OPUS=1)
DEPS=$WORK/boost-deps.txt; : > "$DEPS"
for spec in macosx:arm64-apple-macos14 macosx:x86_64-apple-macos14 iphoneos:arm64-apple-ios17 \
            iphonesimulator:arm64-apple-ios17-simulator iphonesimulator:x86_64-apple-ios17-simulator; do
  sdk=${spec%%:*}; triple=${spec#*:}
  for std in c++17 c++20; do
    for f in "$S"/core/*.cpp "$S"/lib/lib.cpp; do
      case $(basename "$f") in unidata.cpp|emoji_data.cpp) continue;; esac
      xcrun --sdk "$sdk" clang++ -target "$triple" -std=$std "${FLAGS[@]}" "${INC[@]}" -M "$f" \
        | tr ' \\' '\n\n' | grep "^$BOOST_FULL/" >> "$DEPS" || true
    done
  done
done
sort -u "$DEPS" -o "$DEPS"

# 5. install into this directory
rm -rf "$HERE/include" "$HERE/rhvoice" "$HERE/boost"
mkdir -p "$HERE/include" "$HERE/rhvoice/src/core" "$HERE/rhvoice/src/include/core" "$HERE/rhvoice/src/hts_engine" \
  "$HERE/rhvoice/src/lib" "$HERE/rhvoice/src/third-party" "$HERE/rhvoice/licenses" "$HERE/rhvoice/doc/en" \
  "$HERE/rhvoice/patches" "$HERE/boost"
# public C API (moved from src/include so the module exposes no C++ header)
cp "$S/include/RHVoice.h" "$S/include/RHVoice_common.h" "$HERE/include/"
cat > "$HERE/include/module.modulemap" <<'EOF'
module CRHVoice {
    header "RHVoice_common.h"
    header "RHVoice.h"
    header "../port/FasihUnits.h"
    header "../port/FasihLabels.h"
    header "../port/FasihUsage.h"
    header "../port/FasihCapture.h"
    header "../port/FasihLearn.h"
    export *
}
EOF
(cd "$S/core" && cp -- *.cpp *.c *.h *.g "$HERE/rhvoice/src/core/" && cp -R world miniz "$HERE/rhvoice/src/core/")
(cd "$S/include/core" && cp -- *.hpp *.h "$HERE/rhvoice/src/include/core/")
(cd "$S/hts_engine" && cp -- *.c *.h "$HERE/rhvoice/src/hts_engine/")
cp "$S/lib/lib.cpp" "$HERE/rhvoice/src/lib/"
cp -R "$S/third-party/utf8" "$S/third-party/rapidxml" "$S/third-party/sonic" "$HERE/rhvoice/src/third-party/"
cp "$SRC/LICENSE.md" "$SRC/LICENSE_APPLE_APP_STORE.md" "$HERE/rhvoice/"
cp "$SRC/licenses/gpl-2.0.txt" "$SRC/licenses/gpl-3.0.txt" "$HERE/rhvoice/licenses/"
cp "$SRC/doc/en/License.md" "$HERE/rhvoice/doc/en/"
for p in "${ENGINE_PATCHES[@]}"; do cp "$FASIH/engine/$p" "$HERE/rhvoice/patches/"; done
for p in "${OWN_PATCHES[@]}" "${UNIT_PATCHES[@]}"; do cp "$WORK/$p" "$HERE/rhvoice/patches/"; done
cp "$FASIH/LICENSE" "$HERE/rhvoice/patches/LICENSE-Fasih-GPL-3.0.txt"
while read -r f; do
  rel=${f#"$BOOST_FULL"/*/include/}
  mkdir -p "$HERE/boost/$(dirname "$rel")"; cp "$f" "$HERE/boost/$rel"
done < "$DEPS"
printf '%s\n' "$BOOST_LICENSE" > "$HERE/boost/LICENSE_1_0.txt"

# 6. the compiled units: one per source file, each silencing the reviewed third-party warnings
#    (third_party_warnings.h) and then including the file. SwiftPM has no per-target warning flags
#    without unsafeFlags, which an app's package dependency must not use.
rm -rf "$HERE/units"; mkdir -p "$HERE/units"
cat > "$HERE/units/third_party_warnings.h" <<'EOF'
/* Generated by vendor.sh. Warnings that Xcode's default warning set raises in the vendored code and that
   were reviewed as harmless (Sources/CRHVoice/README.md, "Warnings"). Every unit includes this first. */
#pragma clang diagnostic ignored "-Wshorten-64-to-32"
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
#pragma clang diagnostic ignored "-Wdeprecated-builtins"
#pragma clang diagnostic ignored "-Wnull-character"
#pragma clang diagnostic ignored "-Wlogical-op-parentheses"
#pragma clang diagnostic ignored "-Wincompatible-pointer-types-discards-qualifiers"
#pragma clang diagnostic ignored "-Wtautological-compare"
EOF
(cd "$HERE/rhvoice/src" && find core hts_engine lib third-party/sonic -name '*.c' -o -name '*.cpp') | sort | while read -r rel; do
  case $(basename "$rel") in unidata.cpp|emoji_data.cpp|userdict_parser.c) continue;; esac   # #included by others
  unit=$HERE/units/$rel; mkdir -p "$(dirname "$unit")"
  up=$(dirname "$rel" | sed 's|[^/]*|..|g')   # from the unit to units/
  printf '/* Generated by vendor.sh: compiles rhvoice/src/%s */\n#include "%s/third_party_warnings.h"\n#include "%s/../rhvoice/src/%s"\n' \
    "$rel" "$up" "$up" "$rel" > "$unit"
done

echo "RHVoice $BASE + ${ENGINE_PATCHES[*]} + ${OWN_PATCHES[*]} + Fasih's unit engine + ${UNIT_PATCHES[*]};" \
  "sonic $SONIC; $(wc -l < "$DEPS" | tr -d ' ') boost headers"
(cd "$SRC" && git diff --stat)
