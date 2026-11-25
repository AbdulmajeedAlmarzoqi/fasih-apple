#!/bin/bash
# Builds Resources/FasihData (languages, bundled voices, voice catalogue, samples) from a
# checkout of Fasih (https://github.com/riadassoum/Fasih), the way the add-on's
# addon_src/build_release.sh lays out its data, so the engine reads the same files.
#
# A bundled voice is stored ready to speak with the default quality settings
# (24000/voice.data is variants/base.data, the modulation postfilter on, clarity 50),
# so VoiceOver can use it straight from the app bundle, even before the device's first
# unlock. Its patches (variants/*.patch) are kept next to it: other quality settings are
# written from them into the App Group container.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
REPO=${FASIH_UPSTREAM:-$(cd "$ROOT/../upstream/Fasih" && pwd)}
OUT=$ROOT/Resources/FasihData
CORE=${FASIH_CORE:-Aseel Riad Elise}
rm -rf "$OUT"; mkdir -p "$OUT/languages" "$OUT/voices" "$OUT/samples"
cp -R "$REPO/lang/Arabic" "$OUT/languages/"
cp -R "$REPO/lang_fr/French" "$OUT/languages/"
mkdir -p "$OUT/languages/English"; cp -R "$REPO/third_party/rhvoice-english/." "$OUT/languages/English/"
for VN in $CORE; do
  V=$REPO/voices/$VN; D=$OUT/voices/$VN
  mkdir -p "$D/24000" "$D/variants"
  cp "$V/voice.info" "$V/voice.params" "$D/"
  cp "$V/24000/bpf.txt" "$D/24000/"
  cp "$V/variants/base.data" "$D/24000/voice.data"
  [ -s "$V/variants/ms_gain.txt" ] && cp "$V/variants/ms_gain.txt" "$D/24000/"
  for f in "$V"/variants/*; do
    case "$(basename "$f")" in base.data|sharp.patch) ;; *) cp "$f" "$D/variants/";; esac
  done
done
# English voice: Bdl, matched to Aseel's loudness as in the add-on (gain 0.5)
mkdir -p "$OUT/voices/Bdl"; cp -R "$REPO/third_party/rhvoice-bdl/." "$OUT/voices/Bdl/"
rm -f "$OUT/voices/Bdl/README.md"
sed -i '' 's/^gain=.*/gain=0.5/' "$OUT/voices/Bdl/voice.params"
grep -q '^gain=' "$OUT/voices/Bdl/voice.params" || echo "gain=0.5" >> "$OUT/voices/Bdl/voice.params"
cp "$REPO"/addon_src/samples/*.wav "$OUT/samples/"
# licences of what is bundled
mkdir -p "$OUT/licenses"
cp "$REPO/LICENSE" "$OUT/licenses/Fasih-GPL-3.0.txt"
cp "$REPO/third_party/rhvoice-bdl/README.md" "$OUT/licenses/Bdl-README.md" 2>/dev/null || true
python3 "$ROOT/Tools/resources/make_catalog.py" "$REPO" "$OUT" $CORE
du -sh "$OUT"; du -sh "$OUT"/*
