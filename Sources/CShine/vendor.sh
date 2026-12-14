#!/bin/bash
# Re-creates the vendored sources of the CShine target (see README.md) from a shine clone at its
# release tag: the library's sources (src/lib), unchanged, with shine.h as the public header.
# usage: Sources/CShine/vendor.sh SHINE_REPO
# Left out: the encoder program (src/bin), the 3.x compatibility header (layer3.h), the tests,
# the JavaScript build and the tools.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
SHINE=$(cd "${1:?shine repository}" && pwd)
TAG=4.0.0
COMMIT=$(git -C "$SHINE" rev-parse "$TAG^{commit}")

WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
git -C "$SHINE" archive "$COMMIT" | tar -x -C "$WORK"
rm -rf "$HERE/src" "$HERE/include"
mkdir -p "$HERE/src" "$HERE/include"
# the library's sources as its Makefile.am lists them (CORE_SOURCES and psy.c), and their headers
cp "$WORK"/src/lib/*.c "$HERE/src/"
for h in "$WORK"/src/lib/*.h; do
  case "$(basename "$h")" in
    shine.h) cp "$h" "$HERE/include/" ;;
    layer3.h) ;;
    *) cp "$h" "$HERE/src/" ;;
  esac
done
cat > "$HERE/include/module.modulemap" <<'MAP'
module CShine {
    header "shine.h"
    export *
}
MAP
cp "$WORK/COPYING" "$HERE/COPYING"
echo "shine $TAG ($COMMIT): $(ls "$HERE"/src/*.c | wc -l | tr -d ' ') sources"
