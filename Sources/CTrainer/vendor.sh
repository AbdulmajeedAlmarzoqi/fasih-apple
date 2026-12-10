#!/bin/bash
# Re-creates world/ of the CTrainer target (see README.md) from a WORLD clone (github.com/mmorise/World) at the
# commit pyworld 0.3.5 bundles, the pyworld of Fasih's trainer (addon_src/trainer/runtime.json).
# usage: Sources/CTrainer/vendor.sh WORLD_REPO
# Only the analysis files are compiled here; WORLD's common, fft and matlabfunctions code comes from the engine
# (CRHVoice), so the headers must be the engine's own: the script stops if they differ.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
WORLD=$(cd "${1:?WORLD repository}" && pwd)
COMMIT=8d79b88b7dd92e8a132996cf74080b2d6f881b98
if [ -d "$WORLD/.git" ]; then
  [ "$(git -C "$WORLD" rev-parse HEAD)" = "$COMMIT" ] || { echo "WORLD must be at $COMMIT" >&2; exit 1; }
fi
ENGINE=$HERE/../CRHVoice/rhvoice/src/core/world
for h in "$WORLD"/src/world/*.h; do
  cmp -s "$h" "$ENGINE/world/$(basename "$h")" || { echo "$(basename "$h") differs from the engine's WORLD" >&2; exit 1; }
done
rm -rf "$HERE/world"; mkdir -p "$HERE/world/world"
cp "$WORLD"/src/{cheaptrick,d4c,dio,harvest,stonemask}.cpp "$HERE/world/"
cp "$WORLD"/src/world/*.h "$HERE/world/world/"
cp "$WORLD/LICENSE.txt" "$HERE/world/LICENSE-WORLD.txt"
echo "world/ from WORLD $COMMIT"
