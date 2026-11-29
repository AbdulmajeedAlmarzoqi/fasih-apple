#!/bin/bash
# Builds a runnable copy of Fasih's original Python text pipeline (the NVDA add-on's
# synthDrivers/fasih package, without NVDA) so the Swift port can be checked against it.
# usage: Tools/reference/build_reference.sh   (needs python3; makes Tools/reference/build/)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=${FASIH_UPSTREAM:-$(cd "$HERE/../../../upstream/Fasih" && pwd)}
OUT=$HERE/build
T=$REPO/third_party; A=$REPO/addon_src
rm -rf "$OUT"; mkdir -p "$OUT"
VENV=$OUT/venv
python3 -m venv "$VENV"
"$VENV/bin/pip" install -q onnxruntime numpy
D=$OUT/fasih_ref
mkdir -p "$D/arabic/lib/vowelizers" "$D/arabic/lib/tashkeel_engine"
cp "$A/arabic_pipeline.py" "$A/loudness.py" "$REPO/scripts/fr_prep.py" "$D/"
cp "$T"/claritysynth/*.py "$D/arabic/"; cp -r "$T/claritysynth/lib_pure" "$D/arabic/"
cp "$REPO/scripts/ar_prep.py" "$D/arabic/"; touch "$D/arabic/__init__.py" "$D/__init__.py"
# Fasih's diacritizer and letter-to-sound modules (real source since 2.0, no longer patches)
cp "$A"/arabic/*.py "$D/arabic/"
cp -r "$A/pbt" "$D/pbt"; touch "$D/pbt/__init__.py"
cp "$T/rawi/rawi_fasih.onnx" "$T/rawi/vocab.json" "$D/arabic/lib/vowelizers/"
# Rawi helper (same C source as the Windows rawi_host.exe), linked at run time to the pip onnxruntime
ORT_DIR=$("$VENV/bin/python" -I -c "import onnxruntime, os; print(os.path.join(os.path.dirname(onnxruntime.__file__), 'capi'))")
ORT_LIB=$(ls "$ORT_DIR"/libonnxruntime*.dylib | head -1)
clang -O2 -o "$D/arabic/lib/rawi_host" "$A/rawi_host/rawi_host.c" -I"$A/rawi_host"
echo "$ORT_LIB" > "$OUT/ort_lib.txt"
# Barq (tashkeel engine), the same C++ source as Fasih's DLL
B=$T/tashkeel_engine
# (Barq 3's tashkeel.h marks nothing visible outside Windows, so symbols keep default visibility)
clang++ -O3 -std=c++17 -shared -fPIC -DBARQ_EXPORTS -DTASHKEEL_EXPORTS -I"$B/cpp/include" \
  "$B/cpp/src/diacritizer.cpp" "$B/cpp/src/c_api.cpp" -o "$D/arabic/lib/tashkeel_engine/libtashkeel.so"
cp "$B/models/tashkeel_engine.tash" "$D/arabic/lib/tashkeel_engine/"
echo "reference pipeline built in $OUT"
