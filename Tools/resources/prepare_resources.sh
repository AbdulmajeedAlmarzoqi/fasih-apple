#!/bin/bash
# Builds Resources/FasihData (languages, bundled voices, voice catalogue, samples) from a
# checkout of Fasih (https://github.com/riadassoum/Fasih), the way the add-on's
# addon_src/build_release.sh lays out its data, so the engine reads the same files.
#
# A bundled voice is stored ready to speak with the default quality settings
# (24000/voice.data is variants/base.data, the modulation postfilter on, clarity 50),
# so VoiceOver can use it straight from the app bundle, even before the device's first
# unlock. Its patches (variants/*.patch) are kept next to it: other quality settings are
# written from them into the App Group container (Breathiness, from 2.23, from the model itself).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
REPO=${FASIH_UPSTREAM:-$(cd "$ROOT/../upstream/Fasih" && pwd)}
CLDR=${FASIH_CLDR:-$(cd "$ROOT/../upstream/RHVoice/src/third-party/cldr" && pwd)}
OUT=$ROOT/Resources/FasihData
CORE=${FASIH_CORE:-Aseel Riad Elise}
rm -rf "$OUT"; mkdir -p "$OUT/languages" "$OUT/voices" "$OUT/samples"
cp -R "$REPO/lang/Arabic" "$OUT/languages/"
cp "$REPO/addon_src/synthDrivers/fasih/rhvoice_loudness.json" "$OUT/"
python3 "$ROOT/Tools/resources/make_symbol_names.py" "$CLDR" "$OUT"
cp -R "$REPO/lang_fr/French" "$OUT/languages/"
# Fasih 2.1: British English (RP), for Arthur and other British voices, and the bilingual Arabic + English
# language of bilingual voices (Bassam), as the add-on's build_release.sh carries them
cp -R "$REPO/lang_en_gb/EnglishGB" "$OUT/languages/"
cp -R "$REPO/lang/ArabicEnglish" "$OUT/languages/"
mkdir -p "$OUT/languages/English"; cp -R "$REPO/third_party/rhvoice-english/." "$OUT/languages/English/"
# after 3.0: Fasih's question and exclamation intonation for the English voices (lang/build_pitch_mod.sh)
cp "$REPO/lang/English/pitch-mod.dt" "$OUT/languages/English/"
# Fasih 2.23: the bilingual voices' English dictionary is the English voices' own, byte for byte: carried once (about
# 14 MB less), and the engine reads the English language's (fasih-apple-shared-english.patch), where the add-on writes
# the bilingual copy when it first starts
for f in cmulex.fst cmulex.lts; do
  cmp -s "$OUT/languages/English/$f" "$OUT/languages/ArabicEnglish/en/$f" && rm "$OUT/languages/ArabicEnglish/en/$f"
done
# the languages' FSTs in the layout the engine maps instead of reading (fst_map.cpp): Fasih 2.1's English and
# French dictionaries then take none of the speech extension's memory, whose limit is about 375 MB on iOS
TOOLS=$(mktemp -d); trap 'rm -rf "$TOOLS"' EXIT
xcrun clang++ -std=c++17 -O2 -o "$TOOLS/fst_map" "$ROOT/Tools/resources/fst_map.cpp"
find "$OUT/languages" -name '*.fst' -print0 | xargs -0 "$TOOLS/fst_map"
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
  # Fasih 2.23: Breathiness (b6, b12, b20) is made from the base model (VoiceWriter.breathiness); as the add-on's
  # build_release.sh does, each patch is dropped only when the driver's own computation gives exactly the same voice, so
  # a voice it does not match keeps its patch (VoicePatchTests checks the app's computation against the patches)
  python3 - "$REPO/addon_src/synthDrivers/fasih/__init__.py" "$D/24000/voice.data" "$D/variants" <<'PY'
import re, sys, os, struct
src = open(sys.argv[1], encoding="utf-8").read(); d = sys.argv[3]
ns = {"re": re, "sys": sys}
exec(src[src.index("BREATHINESS_DB = "):src.index("def _write_voice(")], ns)
raw = open(sys.argv[2], "rb").read()
for name, db in ns["BREATHINESS_DB"].items():
    pp = os.path.join(d, name + ".patch")
    if not os.path.isfile(pp):
        continue
    pd = open(pp, "rb").read(); want = bytearray(raw); n = struct.unpack_from("<I", pd, 4)[0]; i = 8
    for _ in range(n):
        off, ln = struct.unpack_from("<QI", pd, i); i += 12; want[off:off + ln] = pd[i:i + ln]; i += ln
    got = bytearray(raw)
    if ns["_breathiness"](got, db) and got == want:
        os.remove(pp)
    else:
        print("kept %s (not computed exactly)" % pp)
PY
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
cp "$REPO/licenses/CC-BY-SA-4.0.txt" "$OUT/licenses/"
cp "$REPO/third_party/rhvoice-bdl/README.md" "$OUT/licenses/Bdl-README.md" 2>/dev/null || true
python3 "$ROOT/Tools/resources/make_catalog.py" "$REPO" "$OUT" $CORE
du -sh "$OUT"; du -sh "$OUT"/*
