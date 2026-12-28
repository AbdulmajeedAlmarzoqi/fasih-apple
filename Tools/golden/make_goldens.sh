#!/bin/bash
# Regenerates Tests/Golden/*.jsonl from Fasih's original Python pipeline.
# Needs Tools/reference/build_reference.sh to have been run once. FASIH_UPSTREAM: the upstream checkout, when it is not
# ../upstream/Fasih beside this package (the driver helpers are read from it).
# Fasih 2.2's short-text rule (fewer than 8 Arabic words diacritized by Barq when Rawi or Rawi + Barq is chosen) is on,
# as it ships; the *.no_short_barq goldens are made with FASIH_SHORT_TEXT_BARQ=0, so Rawi on short lines stays tested.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
unset FASIH_SHORT_TEXT_BARQ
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

# ar_textnorm (Sources/FasihClarity): its own corpora, one per area
for c in numbers dates misc hijri options random; do
  run "ar_textnorm.normalize.$c" $REF call arabic.ar_textnorm.normalize < "$C/ar_textnorm_$c.txt"
done
run "ar_textnorm.normalize.v21" $REF call arabic.ar_textnorm.normalize < "$C/ar_textnorm_v21.txt"
ARTN_ALL=$(mktemp); cat "$C"/ar_textnorm_{numbers,dates,misc}.txt > "$ARTN_ALL"
run ar_textnorm.fold_digits $REF call arabic.ar_textnorm.fold_digits < "$ARTN_ALL"; rm -f "$ARTN_ALL"
# normalize(text, opts) with options: ref.py passes none, so the module is called directly
ARTN_OPTS='import json, sys
sys.path.insert(0, sys.argv[1])
from fasih_ref.arabic import ar_textnorm
opts = json.loads(sys.argv[2])
for raw in sys.stdin.read().split("\n"):
    if raw:
        line = raw.replace("\\n", "\n")
        sys.stdout.write(json.dumps({"in": line, "out": ar_textnorm.normalize(line, opts)}, ensure_ascii=False) + "\n")'
artn() { local name=$1 opts=$2; run "ar_textnorm.normalize.opt_$name" "$ROOT/Tools/reference/build/venv/bin/python" -I -c "$ARTN_OPTS" "$ROOT/Tools/reference/build" "$opts"; }
artn hijri '{"hijri": true}' < "$C/ar_textnorm_hijri.txt"
artn hijri_dates '{"hijri": true}' < "$C/ar_textnorm_dates.txt"
for k in numbers ordinals dates times currency percent phone symbols abbrev math roman; do
  artn "no_$k" "{\"$k\": false}" < "$C/ar_textnorm_options.txt"
done
artn all_off '{"numbers": false, "ordinals": false, "dates": false, "times": false, "currency": false, "percent": false, "phone": false, "symbols": false, "abbrev": false, "math": false, "roman": false, "counted": false, "honorifics": false, "unknown": true}' < "$C/ar_textnorm_options.txt"
# ar_textnorm's number words alone (private helpers; num2words' ordinal through _ordinal)
for f in _ar_cardinal _cardinal _ordinal _ordinal_def _ordinal_definite; do
  run "ar_textnorm.$f" $REF call arabic.ar_textnorm.$f < "$C/ar_textnorm_ints.txt"
done

# --- FasihPBT: corpora aimed at each function's branches (Tests/Corpus/pbt_*.txt) ---
# pbtcall: what "ref.py call" cannot express (class methods, two arguments separated by a tab,
# build_flexible_regex's compiled pattern as [pattern, ignorecase], parse_chars_with_diac's objects)
PBT_CALL='
import importlib, json, re, sys
sys.path.insert(0, sys.argv[1])
obj = importlib.import_module("fasih_ref.pbt." + sys.argv[2])
for name in sys.argv[3].split("."):
    obj = getattr(obj, name)
def plain(v):
    if isinstance(v, re.Pattern):
        return [v.pattern, bool(v.flags & re.IGNORECASE)]
    if isinstance(v, (list, tuple)):
        return [plain(x) for x in v]
    if hasattr(v, "base") and hasattr(v, "diac"):
        return [v.base, v.diac]
    return v
for raw in sys.stdin.read().split("\n"):
    if raw == "":
        continue
    line = raw.replace("\\n", "\n")
    try:
        out = plain(obj(*line.split("\t")))
    except Exception as e:
        out = {"error": type(e).__name__}
    sys.stdout.write(json.dumps({"in": line, "out": out}, ensure_ascii=False) + "\n")
'
pbtcall() { "$ROOT/Tools/reference/build/venv/bin/python" -I -c "$PBT_CALL" "$ROOT/Tools/reference/build" "$@"; }
for f in get_single_char_name is_pre_diacritized_spelling name_lone_diacritics; do
  run "pbt_textnorm.$f.pbt_chars" $REF call pbt.pbt_textnorm.$f < "$C/pbt_chars.txt"
done
# (2.23 removed pbt_textnorm.normalize, the whole-text pass Fasih never called; ArNorm, which it ran, is still tested)
run pbt_textnorm.normalize_presentation_forms.pbt_forms $REF call pbt.pbt_textnorm.normalize_presentation_forms < "$C/pbt_forms.txt"
run pbt_textnorm.fold_digits.pbt_norm $REF call pbt.pbt_textnorm.fold_digits < "$C/pbt_norm.txt"
for f in ArNorm.normalize LatinTransliterator.transliterate; do
  run "pbt_textnorm.$f.pbt_norm" pbtcall pbt_textnorm $f < "$C/pbt_norm.txt"
done
for f in Num2WordsAr.to_cardinal Num2WordsAr.to_ordinal ArNorm.ordinal_definite ArNorm.get_diac_minute ArNorm.cardinal; do
  run "pbt_textnorm.$f.pbt_numbers" pbtcall pbt_textnorm $f < "$C/pbt_numbers.txt"
done
for f in dedupe_tanween fix_bare_hamza_vowel swap_tanween_fatha_alif swap_shadda_harakah shadda_before_harakah harakah_before_shadda sukoonize_end_of_sentence; do
  run "pbt_textnorm.$f.pbt_vowelled" $REF call pbt.pbt_textnorm.$f < "$C/pbt_vowelled.txt"
done
run pbt_textnorm.parse_chars_with_diac.pbt_vowelled pbtcall pbt_textnorm parse_chars_with_diac < "$C/pbt_vowelled.txt"
run pbt_textnorm.fix_naa_pronoun.pbt_naa pbtcall pbt_textnorm fix_naa_pronoun < "$C/pbt_naa.txt"
for f in replace_emojis get_emoji_or_symbol_name is_genuine_emoji_or_flag; do
  run "dictionary_manager.$f.pbt_emoji" $REF call pbt.dictionary_manager.$f < "$C/pbt_emoji.txt"
done
run pbt_textnorm.get_single_char_name.pbt_emoji $REF call pbt.pbt_textnorm.get_single_char_name < "$C/pbt_emoji.txt"
run dictionary_manager.apply_default_rules.pbt_rules $REF call pbt.dictionary_manager.apply_default_rules < "$C/pbt_rules.txt"
run dictionary_manager.build_flexible_regex.pbt_flexible pbtcall dictionary_manager build_flexible_regex < "$C/pbt_flexible.txt"
for f in _fix_split _fasih_entry; do
  run "dictionary_manager.$f.pbt_entries" pbtcall dictionary_manager $f < "$C/pbt_entries.txt"
done
# the user dictionary of Tests/Corpus/pbt_userdic (load_user_dictionary reads FASIH_REF_CONFIG)
run dictionary_manager.apply_user_dictionary.pbt_userdic env FASIH_REF_CONFIG="$C/pbt_userdic" $REF call pbt.dictionary_manager.apply_user_dictionary < "$C/pbt_userdic.txt"
run dictionary_manager.apply_user_dictionary.pbt_userdic_all env FASIH_REF_CONFIG="$C/pbt_userdic" $REF call pbt.dictionary_manager.apply_user_dictionary < "$ALL"

# a large real-world corpus: the add-ons' own Arabic documentation and translations
run pipeline_docs_rawi            $REF process --diacritizer rawi < "$C/docs_ar.txt"
run pipeline_docs_barq            $REF process --diacritizer shams < "$C/docs_ar.txt"
run pipeline_docs_fullcase_arabic $REF process --opt full_case=true --opt mixed_priority=arabic < "$C/docs_ar.txt"
run ar_tashkeel.diacritize_strict.barq $REF call arabic.ar_tashkeel.diacritize_strict --diacritizer shams < "$ALL"

# --- Fasih 2.1 (FasihText): Rawi + Barq, and Tests/Corpus/{quran,arabic_v21,english,french_v21,bilingual}.txt ---
run pipeline_rawi_barq $REF process --diacritizer rawi_barq < "$ALL"
run ar_tashkeel.diacritize_strict.rawi_barq $REF call arabic.ar_tashkeel.diacritize_strict --diacritizer rawi_barq < "$ALL"
V21=$(mktemp); cat "$C/quran.txt" "$C/arabic_v21.txt" > "$V21"
run pipeline_v21_rawi      $REF process --diacritizer rawi < "$V21"
run pipeline_v21_barq      $REF process --diacritizer shams < "$V21"
run pipeline_v21_rawi_barq $REF process --diacritizer rawi_barq < "$V21"
# long_run_breaks (the driver sets it for bilingual voices): a pause in stretches of more than 14 words
run pipeline_long_run_breaks $REF process --diacritizer rawi --opt long_run_breaks=true < <(cat "$ALL" "$C/arabic_v21.txt")
run pipeline_v21_fullcase  $REF process --opt full_case=true < "$V21"
run pipeline_v21_nowaqf    $REF process --opt pausal_ending=false < "$V21"
run pipeline_v21_khaled    $REF process --opt lone_alif_tanween=true < "$V21"
# (a lone alif, as Khaled says it, and the other characters as before)
run pipeline_chars_khaled  $REF process --char --opt lone_alif_tanween=true < <(cat "$C/chars.txt"; printf 'ا\n ا \nاً\n')
run ar_tashkeel.diacritize_strict.rawi_barq.v21 $REF call arabic.ar_tashkeel.diacritize_strict --diacritizer rawi_barq < "$V21"
# the stages that work on vowelled text, on the diacritizer's output and the corpora themselves
DIAC21=$(mktemp)
python3 -c "import json,sys; [print(json.loads(l)['out'].replace(chr(10), chr(92)+'n')) for l in open(sys.argv[1], encoding='utf-8')]" "$G/ar_tashkeel.diacritize_strict.rawi_barq.v21.jsonl" > "$DIAC21"
cat "$DIAC21" "$V21" > "$C/diacritized_v21.generated.txt"; rm -f "$DIAC21"
run arabic_pipeline._uthmani.quran $REF call arabic_pipeline._uthmani < "$C/quran.txt"
for f in _fixed_words _phrase_breaks _phrase_breaks_rules _engine_safe; do
  run "arabic_pipeline.$f.v21" $REF call arabic_pipeline.$f < "$C/diacritized_v21.generated.txt"
done
run ar_prep.mark_wasl.v21 $REF call arabic.ar_prep.mark_wasl < "$C/diacritized_v21.generated.txt"
for h in engine_tidy say; do
  run "driver.$h.v21" $REF driver $h < "$V21"
done
SG=$(mktemp); cat "$C/docs_ar.txt" "$C/arabic_v21.txt" "$C/english.txt" > "$SG"
run driver.sentence_groups $REF driver sentence_groups < "$SG"; rm -f "$SG" "$V21"
# English (en_prep, en_homographs) and French (fr_prep), as modules and as the driver calls them
run en_prep.prepare $REF call en_prep.prepare < "$C/english.txt"
run en_homographs.disambiguate $REF call en_homographs.disambiguate < "$C/english.txt"
for h in en en_homographs en_bilingual; do
  run "driver.$h.english" $REF driver $h < "$C/english.txt"
done
run fr_prep.prepare.v21 $REF call fr_prep.prepare < "$C/french_v21.txt"
for h in fr fr_letter; do
  run "driver.$h.french_v21" $REF driver $h < "$C/french_v21.txt"
done
# bilingual voices: what their English is made of, and a whole line as the voice is given it
for h in en_bilingual en_spell_vowelless en_bilingual_breaks en_letters split bilingual; do
  run "driver.$h.bilingual" $REF driver $h < "$C/bilingual.txt"
done

# --- Fasih 2.2 (upstream bd87202; regenerated at d849ae6): Tests/Corpus/*_v22.txt ---
V22=$C/arabic_v22.txt
run pipeline_v22_rawi_barq $REF process --diacritizer rawi_barq < "$V22"
run pipeline_v22_rawi      $REF process --diacritizer rawi < "$V22"
run pipeline_v22_barq      $REF process --diacritizer shams < "$V22"
run pipeline_v22_fullcase  $REF process --opt full_case=true < "$V22"
run pipeline_v22_nowaqf    $REF process --opt pausal_ending=false < "$V22"
run pipeline_v22_mixed_arabic    $REF process --opt mixed_priority=arabic < "$V22"
run pipeline_v22_mixed_secondary $REF process --opt mixed_priority=secondary < "$V22"
run pipeline_v22_noemoji   $REF process --opt read_emojis=false < "$V22"
# proofreading: the harakat as written, the mushaf's pause signs and verse numbers (also with Rawi + Barq, the default)
run pipeline_v22_proofing  $REF process --opt proofing=true < <(cat "$C/quran_v22.txt" "$V22")
run pipeline_v22_proofing_rawi_barq $REF process --diacritizer rawi_barq --opt proofing=true < <(cat "$C/quran_v22.txt" "$V22")
run pipeline_v22_quran     $REF process < "$C/quran_v22.txt"
run pipeline_v22_quran_fullcase $REF process --opt full_case=true < "$C/quran_v22.txt"
# the reading switches, all off (as written), with the textnorm corpora too
TN_OFF="--opt textnorm.counted=false --opt textnorm.dates=false --opt textnorm.hijri=false --opt textnorm.times=false --opt textnorm.currency=false --opt textnorm.abbrev=false --opt textnorm.honorifics=false --opt textnorm.phone=false"
run pipeline_v22_switches_off $REF process $TN_OFF < <(cat "$V22" "$C/ar_textnorm_v22.txt" "$C/ar_textnorm_options.txt")
run pipeline_v22_switches_hijri $REF process --opt textnorm.hijri=true < <(cat "$C/ar_textnorm_v22.txt" "$C/ar_textnorm_dates.txt")
run pipeline_v22_chars      $REF process --char < "$C/chars_v22.txt"
run pipeline_v22_chars_word $REF process < "$C/chars_v22.txt"
# the user's entries, each once on the text as written (Tests/Corpus/pbt_userdic_v22/user-dic.json)
run pipeline_v22_userdic env FASIH_REF_CONFIG="$C/pbt_userdic_v22" $REF process < <(cat "$C/pbt_userdic_v22.txt" "$C/pbt_rules_v22.txt")
run dictionary_manager.apply_user_dictionary.pbt_userdic_v22 env FASIH_REF_CONFIG="$C/pbt_userdic_v22" $REF call pbt.dictionary_manager.apply_user_dictionary < "$C/pbt_userdic_v22.txt"
run dictionary_manager.apply_default_rules.pbt_rules_v22 $REF call pbt.dictionary_manager.apply_default_rules < "$C/pbt_rules_v22.txt"
run pipeline_v22_rules $REF process < "$C/pbt_rules_v22.txt"
for f in replace_emojis is_genuine_emoji_or_flag; do
  run "dictionary_manager.$f.pbt_emoji_v22" $REF call pbt.dictionary_manager.$f < "$C/pbt_emoji_v22.txt"
done
run dictionary_manager.build_flexible_regex.pbt_flexible_v22 pbtcall dictionary_manager build_flexible_regex < "$C/pbt_flexible_v22.txt"
# ar_textnorm: minor units, dates that do not exist, the new switches
run ar_textnorm.normalize.v22 $REF call arabic.ar_textnorm.normalize < "$C/ar_textnorm_v22.txt"
TN22=$(mktemp); cat "$C/ar_textnorm_options.txt" "$C/ar_textnorm_v22.txt" > "$TN22"
for k in counted honorifics phone abbrev; do
  artn "no_${k}_v22" "{\"$k\": false}" < "$TN22"
done
rm -f "$TN22"
# light case: -an after alif and hamza, and on a hamza over alif
for f in light_case pausal_ending; do
  run "ar_prep.$f.v22" $REF call arabic.ar_prep.$f < "$C/vowelled_v22.txt"
done
run arabic_pipeline._uthmani.v22 $REF call arabic_pipeline._uthmani < "$C/quran_v22.txt"
# English, French and the driver
run en_prep.prepare.v22 $REF call en_prep.prepare < "$C/english_v22.txt"
for h in en en_homographs en_us en_bilingual caps_words; do
  run "driver.$h.english_v22" $REF driver $h < "$C/english_v22.txt"
done
run fr_prep.prepare.v22 $REF call fr_prep.prepare < "$C/french_v22.txt"
run driver.fr.french_v22 $REF driver fr < "$C/french_v22.txt"
for h in en_bilingual caps_words bilingual; do
  run "driver.$h.bilingual_v22" $REF driver $h < "$C/bilingual_v22.txt"
done
for h in attach_lone_numbers attach_lone_numbers_arabic_first; do
  run "driver.$h.sequences_v22" $REF driver $h < "$C/sequences_v22.txt"
done
run driver.fallback_ssml.v22 $REF driver fallback_ssml < "$C/ssml_v22.txt"

# --- Fasih 2.21 and 2.22 (upstream d849ae6): Tests/Corpus/*_v222.txt ---
# mixed text: Arabic-Indic numbers before Latin text and their AM/PM, a long run of numbers, the Arabic percent sign;
# light case on hamza and hamzat al-wasl after two prefixes
V222=$C/arabic_v222.txt
run pipeline_v222_rawi           $REF process --diacritizer rawi < "$V222"
run pipeline_v222_rawi_barq      $REF process --diacritizer rawi_barq < "$V222"
run pipeline_v222_barq           $REF process --diacritizer shams < "$V222"
run pipeline_v222_mixed_arabic    $REF process --opt mixed_priority=arabic < "$V222"
run pipeline_v222_mixed_secondary $REF process --opt mixed_priority=secondary < "$V222"
run ar_textnorm.normalize.v222 $REF call arabic.ar_textnorm.normalize < "$C/ar_textnorm_v222.txt"
artn no_percent_v222 '{"percent": false}' < "$C/ar_textnorm_v222.txt"
# the driver: a number sent alone after English text, and a message of only punctuation
for h in attach_lone_numbers attach_lone_numbers_arabic_first; do
  run "driver.$h.sequences_v222" $REF driver $h < "$C/sequences_v222.txt"
done
for h in engine_tidy say; do
  run "driver.$h.punct_v222" $REF driver $h < "$C/punct_v222.txt"
done
# English: ordinals, clock times, short weekday and month names
run en_prep.prepare.v222 $REF call en_prep.prepare < "$C/english_v222.txt"
for h in en en_us en_bilingual; do
  run "driver.$h.english_v222" $REF driver $h < "$C/english_v222.txt"
done

# --- Fasih 2.23 (upstream 8216663): Tests/Corpus/*_v223.txt ---
# the name of God joining the word before it (also when written with the wasla) and before a punctuation mark, اللهم at
# a pause, تالله; Qur'anic spellings and the other words of the grammar change (read by the language's g2p, not here)
V223=$C/arabic_v223.txt
run pipeline_v223_rawi      $REF process --diacritizer rawi < "$V223"
run pipeline_v223_rawi_barq $REF process --diacritizer rawi_barq < "$V223"
run pipeline_v223_barq      $REF process --diacritizer shams < "$V223"
run pipeline_v223_fullcase  $REF process --opt full_case=true < "$V223"
run pipeline_v223_nowaqf    $REF process --opt pausal_ending=false < "$V223"
run pipeline_v223_proofing  $REF process --opt proofing=true < "$V223"
run ar_g2p._fix_allah_diacritics.v223 $REF call arabic.ar_g2p._fix_allah_diacritics < <(cat "$V223" "$C/vowelled_v223.txt")
for f in mark_wasl pausal_ending light_case; do
  run "ar_prep.$f.v223" $REF call arabic.ar_prep.$f < <(cat "$C/vowelled_v223.txt" "$V223")
done
# English: AM. or p.m. ending a sentence keeps its full stop
run en_prep.prepare.v223 $REF call en_prep.prepare < "$C/english_v223.txt"
for h in en en_us en_bilingual; do
  run "driver.$h.english_v223" $REF driver $h < "$C/english_v223.txt"
done
# the driver: no sentence cut at a dot after a digit (ordinals, thousands)
for h in sentences sentence_groups; do
  run "driver.$h.v223" $REF driver $h < "$C/sentences_v223.txt"
done
# 2.23 (upstream 7c0ef2f, bfc7d59): the longest piece of a sentence is the user's (piece_limit; 0: whole sentences),
# for _sentences and for the neural voices' _neural_pieces; 400 is what they did before
LONG=$(mktemp); cat "$C/long_sentences_v223.txt" "$C/docs_ar.txt" "$C/sentences_v223.txt" > "$LONG"
for n in 0 100 400; do
  run "driver.sentences.limit$n.v223" $REF driver sentences --limit $n < "$LONG"
  run "driver.neural_pieces.limit$n.v223" $REF driver neural_pieces --limit $n < "$LONG"
done
rm -f "$LONG"

# --- Fasih 2.23's audit (upstream bf60fdb): Tests/Corpus/*_v223_audit.txt ---
# the name of God keeping the case ending written on it and with every prefix (وَلِلَّه، فَلِلَّه، أَبِاللَّه، يَاللَّه), joined
# عبد names after و، ف، ب or ل; amounts with thousands and decimals or a currency word, an hour alone with its part of
# the day, a written ص giving way to a 24-hour time, phone numbers with +1 or (555), very long runs of digits
VA=$C/arabic_v223_audit.txt
run pipeline_v223_audit_rawi      $REF process --diacritizer rawi < "$VA"
run pipeline_v223_audit_rawi_barq $REF process --diacritizer rawi_barq < "$VA"
run pipeline_v223_audit_barq      $REF process --diacritizer shams < "$VA"
run pipeline_v223_audit_fullcase  $REF process --opt full_case=true < "$VA"
run pipeline_v223_audit_nowaqf    $REF process --opt pausal_ending=false < "$VA"
run pipeline_v223_audit_proofing  $REF process --opt proofing=true < "$VA"
run ar_g2p._fix_allah_diacritics.v223_audit $REF call arabic.ar_g2p._fix_allah_diacritics < <(cat "$C/vowelled_v223_audit.txt" "$VA")
run ar_textnorm.normalize.v223_audit $REF call arabic.ar_textnorm.normalize < "$C/ar_textnorm_v223_audit.txt"
for k in phone currency times percent; do
  artn "no_${k}_v223_audit" "{\"$k\": false}" < "$C/ar_textnorm_v223_audit.txt"
done

# --- Fasih 3.0's review (upstream 7255e18), in 3.0.1: Tests/Corpus/*_v301.txt ---
# words written without their hamza, the vowelled check on the text as typed, a madda on a long alif, a time with AM or PM
# and a temperature in Latin letters after Arabic, dates year first or in the American order, ISO time stamps, a decimal
# comma before a scale word, the titles د. and م. at a line's start, أ.د., and sentences that end with a number
V301=$C/arabic_v301.txt
run pipeline_v301_rawi      $REF process --diacritizer rawi < "$V301"
run pipeline_v301_rawi_barq $REF process --diacritizer rawi_barq < "$V301"
run pipeline_v301_barq      $REF process --diacritizer shams < "$V301"
run pipeline_v301_fullcase  $REF process --opt full_case=true < "$V301"
run pipeline_v301_nowaqf    $REF process --opt pausal_ending=false < "$V301"
run pipeline_v301_mixed_arabic    $REF process --opt mixed_priority=arabic < "$V301"
run pipeline_v301_mixed_secondary $REF process --opt mixed_priority=secondary < "$V301"
run pipeline_v301_quran     $REF process < "$C/quran_v301.txt"
run pipeline_v301_quran_proofing $REF process --opt proofing=true < "$C/quran_v301.txt"
run arabic_pipeline._uthmani.v301 $REF call arabic_pipeline._uthmani < "$C/quran_v301.txt"
run ar_prep.mark_wasl.v301  $REF call arabic.ar_prep.mark_wasl < <(cat "$C/vowelled_v301.txt" "$V301")
run ar_textnorm.normalize.v301 $REF call arabic.ar_textnorm.normalize < "$C/ar_textnorm_v301.txt"
for k in dates times abbrev; do
  artn "no_${k}_v301" "{\"$k\": false}" < "$C/ar_textnorm_v301.txt"
done
for h in sentences sentence_groups; do
  run "driver.$h.v301" $REF driver $h < "$C/sentences_v301.txt"
done

# --- Fasih's changes after 3.0 (upstream c86931f), in 3.0.2: Tests/Corpus/*_v302.txt ---
V302=$C/arabic_v302.txt
run pipeline_v302_rawi      $REF process --diacritizer rawi < "$V302"
run pipeline_v302_rawi_barq $REF process --diacritizer rawi_barq < "$V302"
run pipeline_v302_barq      $REF process --diacritizer shams < "$V302"
run pipeline_v302_fullcase  $REF process --opt full_case=true < "$V302"
run pipeline_v302_nowaqf    $REF process --opt pausal_ending=false < "$V302"
run pipeline_v302_mixed_arabic    $REF process --opt mixed_priority=arabic < "$V302"
run pipeline_v302_mixed_secondary $REF process --opt mixed_priority=secondary < "$V302"
for f in pausal_ending script_wasl; do
  run "ar_prep.$f.v302" $REF call arabic.ar_prep.$f < "$C/vowelled_v302.txt"
done
run dictionary_manager.apply_default_rules.v302 $REF call pbt.dictionary_manager.apply_default_rules < "$V302"
run ar_textnorm.normalize.v302 $REF call arabic.ar_textnorm.normalize < "$C/ar_textnorm_v302.txt"

# --- Fasih 3.1 through 3.2, including inputs from upstream's language tests ---
V32=$C/arabic_v32.txt
run pipeline_v32_rawi      $REF process --diacritizer rawi < "$V32"
run pipeline_v32_rawi_barq $REF process --diacritizer rawi_barq < "$V32"
run pipeline_v32_barq      $REF process --diacritizer shams < "$V32"
run pipeline_v32_secondary $REF process --mark-numbers --opt numbers_voice=secondary < "$C/number_voice_v32.txt"
run pipeline_v32_auto      $REF process --mark-numbers --opt mixed_priority=secondary < "$C/number_voice_v32.txt"
run pipeline_v32_quran     $REF process < "$C/quran_v32.txt"
run pipeline_v32_proofing  $REF process --opt proofing=true < "$C/quran_v32.txt"
run pipeline_v32_standard  $REF process --opt standard_spelling=true < "$C/quran_v32.txt"
run arabic_pipeline._uthmani.v32 $REF call arabic_pipeline._uthmani < "$C/quran_v32.txt"
run arabic_pipeline._hidden_a.v32 $REF call arabic_pipeline._hidden_a < "$C/vowelled_v32.txt"
run ar_prep.mark_wasl.v32  $REF call arabic.ar_prep.mark_wasl < "$C/vowelled_v32.txt"
run ar_textnorm.normalize.v32 $REF call arabic.ar_textnorm.normalize < "$C/ar_textnorm_v32.txt"
run driver.fr.french_v32 $REF driver fr < "$C/french_v32.txt"
for h in en en_homographs en_bilingual en_us; do
  run "driver.$h.english_v32" $REF driver "$h" < "$C/english_v32.txt"
done

# --- the short-text rule off (FASIH_SHORT_TEXT_BARQ=0): Rawi and Rawi + Barq on short lines too ---
export FASIH_SHORT_TEXT_BARQ=0
run pipeline_rawi.no_short_barq      $REF process --diacritizer rawi < "$ALL"
run pipeline_rawi_barq.no_short_barq $REF process --diacritizer rawi_barq < "$ALL"
run pipeline_v22_rawi.no_short_barq      $REF process --diacritizer rawi < "$V22"
run pipeline_v22_rawi_barq.no_short_barq $REF process --diacritizer rawi_barq < "$V22"
run ar_tashkeel.diacritize_strict.no_short_barq $REF call arabic.ar_tashkeel.diacritize_strict < "$ALL"
run ar_tashkeel.diacritize_strict.rawi_barq.no_short_barq $REF call arabic.ar_tashkeel.diacritize_strict --diacritizer rawi_barq < "$ALL"
unset FASIH_SHORT_TEXT_BARQ

# --- Fasih 2.2's German, Norwegian and Turkish front ends (scripts/{de,nb,tr}_prep.py): self-contained modules, run
# from the upstream checkout with the system's Python. As the driver calls them (_other_prep: the text unchanged where
# the module raises), and as the trainer's make_ssml.py prepares a recording's text (2.23: the module first, then a
# sentence end inside it a comma, by scripts/sentence_ends.py: a stop before a space and what starts a sentence, not
# after an abbreviation or between digits).
UPSTREAM=${FASIH_UPSTREAM:-$ROOT/../upstream/Fasih}
OTHER_PREP='
import importlib, json, re, sys
sys.path.insert(0, sys.argv[1])
mod = importlib.import_module(sys.argv[2])
for raw in sys.stdin.read().split("\n"):
    if raw == "":
        continue
    line = raw.replace("\\n", "\n")
    text = line.strip() if sys.argv[3] == "training" else line
    try:
        out = mod.prepare(text)
    except Exception:
        out = text
    if sys.argv[3] == "training":
        from sentence_ends import ends_to_commas
        out = ends_to_commas(out)
    sys.stdout.write(json.dumps({"in": line, "out": out}, ensure_ascii=False) + "\n")
'
for pair in de:german nb:norwegian tr:turkish; do
  code=${pair%%:*}; corpus=${pair#*:}
  for mode in driver training; do
    run "${code}_prep.prepare.$mode" python3 -I -c "$OTHER_PREP" "$UPSTREAM/scripts" "${code}_prep" "$mode" < "$C/${corpus}_v22.txt"
    # 2.23: ordinals, thousands and decimals beside sentence ends
    run "${code}_prep.prepare.$mode.v223" python3 -I -c "$OTHER_PREP" "$UPSTREAM/scripts" "${code}_prep" "$mode" < "$C/${corpus}_v223.txt"
  done
done
# 2.23's audit: German decimals written with a point (1.5 kg), beside thousands dots and dates
run de_prep.prepare.driver.v223_audit python3 -I -c "$OTHER_PREP" "$UPSTREAM/scripts" de_prep driver < "$C/german_v223_audit.txt"
