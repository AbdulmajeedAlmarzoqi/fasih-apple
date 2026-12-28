#!/bin/bash
# Builds a runnable copy of Fasih's original Python text pipeline (the NVDA add-on's
# synthDrivers/fasih package, without NVDA) so the Swift port can be checked against it.
# usage: Tools/reference/build_reference.sh   (needs python3; makes Tools/reference/build/)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=${FASIH_UPSTREAM:-$(cd "$HERE/../../../upstream/Fasih" && pwd)}
OUT=$HERE/build
T=$REPO/third_party; A=$REPO/addon_src
mkdir -p "$OUT"
VENV=$OUT/venv
python3 -m venv "$VENV"
D=$OUT/fasih_ref
rm -rf "$D"
mkdir -p "$D/arabic/lib/vowelizers" "$D/arabic/lib/tashkeel_engine"
cp "$A/arabic_pipeline.py" "$A/loudness.py" "$REPO/scripts/fr_prep.py" "$REPO/scripts/en_prep.py" \
  "$REPO/scripts/en_homographs.py" "$REPO/scripts/en_homograph_model.tsv" "$REPO/tools/lexicons/en_homographs.tsv" "$D/"
# 2.2: fr_prep reads its aspirated-h words from a file beside it
cp "$REPO/scripts/fr_h_aspire.txt" "$D/"
cp "$T"/claritysynth/*.py "$D/arabic/"; cp -r "$T/claritysynth/lib_pure" "$D/arabic/"
cp "$REPO/scripts/ar_prep.py" "$REPO/scripts/quran_prep.py" "$D/arabic/"; touch "$D/arabic/__init__.py" "$D/__init__.py"
# Fasih's diacritizer and letter-to-sound modules (real source since 2.0, no longer patches)
cp "$A"/arabic/*.py "$A/arabic/ar_fixed.tsv" "$A/arabic/ar_pauses.json" "$D/arabic/"
cp -r "$A/pbt" "$D/pbt"; touch "$D/pbt/__init__.py"
cp "$T/rawi/rawi_fasih.rawn" "$T/rawi/vocab.json" "$D/arabic/lib/vowelizers/"
# Rawi: Fasih 3.1.2's in-process C library, as loaded by ar_tashkeel.py.
# (2.2's rawi_native.c declares two of its kernel switches only where the x86 kernels are built, and fit_kernel uses
# them everywhere: they are declared first on other processors, as the x86 build has them, 0. 2.23's int8 projection,
# proj_i8_k and proj_i8_fn, likewise: elsewhere the int8 weights are made float at load, and neither is ever called)
RN=$OUT/rawi_native.c
{ printf '#if !((defined(__x86_64__) || defined(__i386__)) && defined(__GNUC__))\n#include <stdint.h>\nstatic int use_h = 0, upk_w = 0;\n'
  printf 'static void (*proj_i8_k)(const int8_t *, const float *, int, int, const float *, int, float *) = 0;\n'
  printf 'static void proj_i8_fn(const int8_t *Q, const float *s, int rows, int in, const float *X, int n, float *out) { (void)Q; (void)s; (void)rows; (void)in; (void)X; (void)n; (void)out; }\n#endif\n'
  # Rename Rawi's layer buffers: y0 and y1 are also Darwin math.h function names.
  sed -E 's/[[:<:]]y([01])[[:>:]]/rawi_layer_\1/g' "$A/rawi_host/rawi_native.c"; } > "$RN"
clang -O2 -shared -DRAWI_LIBRARY -o "$D/arabic/lib/librawi.so" "$RN" -lm
echo "-" > "$OUT/ort_lib.txt"   # 2.0's onnxruntime path, no longer used
# Barq (tashkeel engine), the same C++ source as Fasih's DLL
B=$T/tashkeel_engine
# (Barq 3's tashkeel.h marks nothing visible outside Windows, so symbols keep default visibility)
clang++ -O3 -std=c++17 -shared -fPIC -DBARQ_EXPORTS -DTASHKEEL_EXPORTS -I"$B/cpp/include" \
  "$B/cpp/src/diacritizer.cpp" "$B/cpp/src/c_api.cpp" -o "$D/arabic/lib/tashkeel_engine/libtashkeel.so"
cp "$B/models/tashkeel_engine.tash" "$D/arabic/lib/tashkeel_engine/"
echo "reference pipeline built in $OUT"
