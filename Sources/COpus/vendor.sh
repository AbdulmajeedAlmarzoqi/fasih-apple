#!/bin/bash
# Re-creates the vendored sources of the COpus target (see README.md) from an Opus clone at the
# release tag Fasih's premium voices are built with (unit/build_engine.sh: v1.5.2).
# usage: Sources/COpus/vendor.sh OPUS_REPO
# The float build of libopus as its own source lists give it (celt_sources.mk, silk_sources.mk,
# opus_sources.mk): no DNN (DRED, OSCE, deep PLC), no hand-written SIMD, no demos or tests.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
OPUS=$(cd "${1:?Opus repository}" && pwd)
TAG=v1.5.2
COMMIT=$(git -C "$OPUS" rev-parse "$TAG^{commit}")

# the variables of the given .mk file, as a list of paths
mk() { awk -v want="$2" '
  /^[A-Z0-9_]+ *=/ { split($0, a, "="); name = a[1]; gsub(/ /, "", name); keep = (name == want); sub(/^[^=]*=/, "") }
  keep { gsub(/\\/, ""); for (i = 1; i <= NF; i++) print $i }' "$OPUS/$1"; }

WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
git -C "$OPUS" archive "$COMMIT" | tar -x -C "$WORK"
rm -rf "$HERE/celt" "$HERE/silk" "$HERE/src" "$HERE/include"
mkdir -p "$HERE/include"
SOURCES=$( (mk celt_sources.mk CELT_SOURCES; mk silk_sources.mk SILK_SOURCES; mk silk_sources.mk SILK_SOURCES_FLOAT
            mk opus_sources.mk OPUS_SOURCES; mk opus_sources.mk OPUS_SOURCES_FLOAT) | sort -u)
for f in $SOURCES; do mkdir -p "$HERE/$(dirname "$f")"; cp "$WORK/$f" "$HERE/$f"; done
# every header of the compiled folders (the SIMD folders' headers are only included when their
# OPUS_*_MAY_HAVE_* macros are set, which this build never does)
(cd "$WORK" && find celt silk src -name '*.h' -not -path '*/dnn/*') | while read -r h; do
  mkdir -p "$HERE/$(dirname "$h")"; cp "$WORK/$h" "$HERE/$h"
done
cp "$WORK"/include/*.h "$HERE/include/"
cat > "$HERE/include/module.modulemap" <<'EOF'
module COpus {
    header "opus.h"
    export *
}
EOF
cp "$WORK/COPYING" "$HERE/COPYING"
echo "Opus $TAG ($COMMIT): $(echo "$SOURCES" | wc -l | tr -d ' ') sources"
