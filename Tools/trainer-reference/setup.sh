#!/bin/bash
# The original trainer's Python environment, to make the reference the native trainer is checked against
# (Tests/FasihTrainerTests/ReferenceTests.swift): Python 3.12 and the packages of the original's
# addon_src/trainer/runtime.json, in Tools/trainer-reference/build/ (needs uv), and RHVoice's label maker built against
# this project's engine (the same labels the trainer used: make-hts-labels.cpp is unchanged from RHVoice's base commit).
# usage: Tools/trainer-reference/setup.sh RHVOICE_REPO
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
RHV=$(cd "${1:?RHVoice repository}" && pwd)
B=$HERE/build
mkdir -p "$B/bin"
uv venv --python 3.12.10 "$B/venv"
uv pip install --python "$B/venv/bin/python" numpy==2.5.5 scipy==1.18.1 scikit-learn==1.9.1 numba==0.68.1 \
  llvmlite==0.50.0 pyworld==0.3.5 soundfile==0.14.0 soxr==1.2.0 setuptools==80.10.2
(cd "$REPO" && swift build -c release --target CRHVoice && swift build -c release --target COpus)
R=$REPO/Sources/CRHVoice/rhvoice/src
xcrun clang++ -O2 -std=gnu++17 -w -D_LIBCPP_ENABLE_CXX17_REMOVED_UNARY_BINARY_FUNCTION -D_LIBCPP_DISABLE_DEPRECATION_WARNINGS \
  -I"$REPO/Sources/CRHVoice/include" -I"$R/include" -I"$R/hts_engine" -I"$R/third-party/utf8" -I"$R/third-party/rapidxml" \
  -I"$REPO/Sources/CRHVoice/boost" -I"$RHV/src/third-party/tclap" -o "$B/bin/RHVoice-make-hts-labels" \
  "$RHV/src/utils/make-hts-labels.cpp" "$REPO/.build/release/CRHVoice.o" "$REPO/.build/release/COpus.o" -framework Accelerate
# premium voices: Fasih's fasih-us-encode and fasih-us-usage (its unit/src), with this project's libopus
UP=${FASIH_UPSTREAM:-$REPO/../upstream/Fasih}
U=$UP/unit/src
xcrun clang -O2 -c -w -o "$B/bin/miniz.o" "$U/miniz/miniz.c"
xcrun clang++ -O2 -std=c++17 -w -I"$REPO/Sources/COpus/include" -o "$B/bin/fasih-us-encode" "$U/us_encode.cpp" "$REPO/.build/release/COpus.o"
xcrun clang++ -O2 -std=c++17 -w -DFASIH_US_OPUS -I"$U" -I"$REPO/Sources/COpus/include" -o "$B/bin/fasih-us-usage" \
  "$U/us_usage.cpp" "$U/us_core.cpp" "$U/us_vocoder.cpp" "$B/bin/miniz.o" "$REPO/.build/release/COpus.o"
# compact voices: the engine as a library for the original's calibration (ctypes)
xcrun clang++ -dynamiclib -o "$B/bin/libRHVoice.dylib" "$REPO/.build/release/CRHVoice.o" "$REPO/.build/release/COpus.o" \
  -framework Accelerate -install_name @rpath/libRHVoice.dylib
echo "ready: $B/venv/bin/python Tools/trainer-reference/make_reference.py CORPUS OUT [workers] [language] [gender]"
