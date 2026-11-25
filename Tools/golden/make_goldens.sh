#!/bin/bash
# Regenerates Tests/Golden/*.jsonl from Fasih's original Python pipeline.
# Needs Tools/reference/build_reference.sh to have been run once.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
REF="$ROOT/Tools/reference/build/venv/bin/python -I $ROOT/Tools/reference/ref.py"
C=$ROOT/Tests/Corpus; G=$ROOT/Tests/Golden
mkdir -p "$G"
ALL=$(mktemp); trap 'rm -f "$ALL"' EXIT
cat "$C/arabic.txt" "$C/screen_reader.txt" "$C/mixed.txt" > "$ALL"
run() { local name=$1; shift; "$@" > "$G/$name.jsonl"; echo "$name: $(wc -l < "$G/$name.jsonl") cases"; }

# whole pipeline (arabic_pipeline.process), as the driver calls it
run pipeline_rawi            $REF process --diacritizer rawi < "$ALL"
run pipeline_barq            $REF process --diacritizer shams < "$ALL"
run pipeline_chars           $REF process --char < "$C/chars.txt"
run pipeline_chars_word      $REF process < "$C/chars.txt"
run pipeline_fullcase        $REF process --opt full_case=true < "$ALL"
run pipeline_nowaqf          $REF process --opt pausal_ending=false < "$ALL"
run pipeline_noemoji         $REF process --opt read_emojis=false < "$ALL"
run pipeline_mixed_arabic    $REF process --opt mixed_priority=arabic < "$ALL"
run pipeline_mixed_secondary $REF process --opt mixed_priority=secondary < "$ALL"

# single modules
for f in normalize_presentation_forms get_single_char_name is_pre_diacritized_spelling dedupe_tanween fix_bare_hamza_vowel swap_tanween_fatha_alif; do
  run "pbt_textnorm.$f" $REF call pbt.pbt_textnorm.$f < "$ALL"
done
run pbt_textnorm.get_single_char_name.chars $REF call pbt.pbt_textnorm.get_single_char_name < "$C/chars.txt"
for f in apply_user_dictionary apply_default_rules replace_emojis; do
  run "dictionary_manager.$f" $REF call pbt.dictionary_manager.$f < "$ALL"
done
run ar_textnorm.normalize $REF call arabic.ar_textnorm.normalize < "$ALL"
# the diacritizer alone (ar_tashkeel.diacritize_strict, Rawi), and its output as the input of
# the stages that work on vowelled text
run ar_tashkeel.diacritize_strict $REF call arabic.ar_tashkeel.diacritize_strict < "$ALL"
DIAC=$(mktemp)
python3 -c "import json,sys; [print(json.loads(l)['out'].replace(chr(10), chr(92)+'n')) for l in open(sys.argv[1], encoding='utf-8')]" "$G/ar_tashkeel.diacritize_strict.jsonl" > "$DIAC"
cat "$DIAC" "$C/vowelled.txt" > "$C/diacritized.generated.txt"; rm -f "$DIAC"
for f in mark_wasl pausal_ending light_case normalize; do
  run "ar_prep.$f" $REF call arabic.ar_prep.$f < "$C/diacritized.generated.txt"
done
for f in dedupe_tanween fix_bare_hamza_vowel swap_tanween_fatha_alif; do
  run "pbt_textnorm.$f.vowelled" $REF call pbt.pbt_textnorm.$f < "$C/diacritized.generated.txt"
done
run fr_prep.prepare $REF call fr_prep.prepare < "$C/french.txt"
run driver.split     $REF driver split < "$ALL"
run driver.sentences $REF driver sentences < "$ALL"
run driver.latin     $REF driver latin < "$C/mixed.txt"
