"""Run Fasih's original Python text pipeline (built by build_reference.sh) outside NVDA.

Used to make the golden files the Swift port is tested against.

  ref.py process [--diacritizer rawi|shams] [--opt key=value ...] [--char] [--mark-numbers] < lines.txt
      one JSON object per input line: {"in": ..., "out": ...}; arabic_pipeline.process()
      (--opt textnorm.<key>=false sets one of ar_textnorm's options, as the driver's reading switches do)
  ref.py call module.function < lines.txt
      calls one function of the pipeline on each line, e.g. arabic.ar_prep.mark_wasl,
      pbt.pbt_textnorm.normalize_presentation_forms, arabic.ar_textnorm.normalize
  ref.py driver split|sentences|latin < lines.txt
      the driver's own helpers (script split, sentence split, Latin transliteration)
  ref.py driver sentences|neural_pieces --limit N < lines.txt
      Fasih 2.23's "Longest piece of a sentence" (piece_limit): _sentences and _neural_pieces with the limit N (0: every
      sentence whole); without --limit, _sentences uses 400, as the driver does when no setting is given
  ref.py driver sentence_groups|engine_tidy|say|en|en_homographs|en_bilingual|en_spell_vowelless|
                en_bilingual_breaks|en_letters|fr|fr_letter|bilingual < lines.txt
      Fasih 2.1's helpers: _sentence_groups, _engine_tidy, what say() does to a message's first
      text (_engine_tidy, then a wasl alif at its start spoken), _en (homographs off / on),
      _en_bilingual and its parts, the English letter names of a bilingual voice's spelling
      (_EN_LETTERS), _fr, French letter names in character mode (fr_prep.letter_name of a
      single character), and the text a bilingual voice is given for a line (the pipeline with
      long_run_breaks, then _split_by_script, with _en_bilingual on the Latin runs)
  ref.py driver en_us|caps_words|attach_lone_numbers|attach_lone_numbers_arabic_first|fallback_ssml < lines.txt
      Fasih 2.2's helpers: _en for an American English voice (day_first=False), _caps_words, _attach_lone_numbers
      on a line's pieces separated by tabs (<char on> and <char off> stand for CharacterModeCommand), and
      _fallback_ssml (the SSML tried again when the engine refuses a message)

The short-text rule of 2.2 (fewer than 8 Arabic words diacritized by Barq when Rawi or Rawi + Barq is chosen) is
on unless FASIH_SHORT_TEXT_BARQ=0 is in the environment, as in the add-on.

Input lines may use \\n escapes for line breaks.
"""
import json
import os
import sys
import importlib

HERE = os.path.dirname(os.path.abspath(__file__))
BUILD = os.path.join(HERE, "build")
sys.path.insert(0, BUILD)
with open(os.path.join(BUILD, "ort_lib.txt")) as f:
    os.environ["RAWI_ORT_LIB"] = f.read().strip()

import fasih_ref.arabic_pipeline as ap  # noqa: E402

CONFIG = os.environ.get("FASIH_REF_CONFIG", os.path.join(BUILD, "config"))
os.makedirs(CONFIG, exist_ok=True)


def lines():
    for raw in sys.stdin.read().split("\n"):
        if raw == "":
            continue
        yield raw.replace("\\n", "\n")


def emit(obj):
    sys.stdout.write(json.dumps(obj, ensure_ascii=False) + "\n")


def _driver_ns():
    """The helper functions Fasih's NVDA driver defines (script split, sentences)."""
    import re
    import types
    import unicodedata
    upstream = os.environ.get("FASIH_UPSTREAM", os.path.join(HERE, "..", "..", "..", "upstream", "Fasih"))
    # the driver is real source since Fasih 2.0 (no longer a patch of RHVoice's driver)
    with open(os.path.join(upstream, "addon_src", "synthDrivers", "fasih", "__init__.py"), encoding="utf-8") as f:
        src = f.read()
    a = src.index("_AR_RANGES = ")
    b = src.index("class SynthDriver(SynthDriver):", a)
    # (_en and _fr import en_prep and fr_prep relatively: the package is fasih_ref; a failure is
    # logged with exc_info, which print does not take)
    ns = {"arabic_pipeline": ap, "unicodedata": unicodedata, "re": re, "_": lambda t: t, "os": os,
          "threading": __import__("threading"), "__name__": "fasih_ref._driver", "__package__": "fasih_ref",
          "log": types.SimpleNamespace(error=lambda *a, **k: print(*a, file=sys.stderr))}
    exec(src[a:b], ns)
    # 2.1: the English letter names (above _AR_RANGES, among the engine's classes)
    e = src.index("_EN_LETTERS = ")
    exec(src[e:src.index("\n\n", e)], ns)
    # 2.2: the SSML tried again when the engine refuses a message (above _EN_LETTERS)
    e = src.index("_KEEP_IN_FALLBACK = ")
    exec(src[e:src.index("def _refusal_cue", e)], ns)

    class CharacterModeCommand:            # NVDA's speech command, as _attach_lone_numbers sees it
        def __init__(self, state):
            self.state = state
    ns.setdefault("CharacterModeCommand", CharacterModeCommand)
    return ns


def main():
    args = sys.argv[1:]
    if not args:
        print(__doc__)
        return 2
    cmd = args.pop(0)
    if cmd == "process":
        diac = "rawi"
        char = False
        mark_numbers = False
        while args:
            a = args.pop(0)
            if a == "--diacritizer":
                diac = args.pop(0)
            elif a == "--mark-numbers":
                mark_numbers = True
            elif a == "--char":
                char = True
            elif a == "--opt":
                k, _, v = args.pop(0).partition("=")
                v = {"true": True, "false": False}.get(v.lower(), v)
                if k.startswith("textnorm."):
                    ap.options.setdefault("textnorm", {})[k.split(".", 1)[1]] = v
                else:
                    ap.options[k] = v
        ap.options["diacritizer"] = diac
        ap.init_dictionaries(CONFIG)
        ap._boot()
        ap._set_diacritizer_now(diac)   # 2.2: set_diacritizer loads on a thread of its own
        for line in lines():
            emit({"in": line, "out": ap.process(line, diacritize=not char, mark_numbers=mark_numbers)})
    elif cmd == "call":
        mod, _, fn = args.pop(0).rpartition(".")
        diac = args.pop(1) if len(args) > 1 and args[0] == "--diacritizer" else "rawi"
        ap.options["diacritizer"] = diac
        ap.init_dictionaries(CONFIG)
        ap._boot()
        ap._set_diacritizer_now(diac)   # 2.2: set_diacritizer loads on a thread of its own
        m = importlib.import_module("fasih_ref." + mod)
        f = getattr(m, fn)
        for line in lines():
            try:
                out = f(line)
            except Exception as e:  # recorded, so the port can match failures too
                out = {"error": type(e).__name__}
            emit({"in": line, "out": out})
    elif cmd == "driver":
        what = args.pop(0)
        limit = None
        if "--limit" in args:
            k = args.index("--limit")
            limit = int(args[k + 1])
            del args[k:k + 2]
        ns = _driver_ns()
        if what == "bilingual":
            diac = args.pop(1) if len(args) > 1 and args[0] == "--diacritizer" else "rawi_barq"
            ap.options["diacritizer"] = diac
            ap.options["long_run_breaks"] = True     # what the driver sets for a bilingual voice
            ap.init_dictionaries(CONFIG)
            ap._boot()
            ap._set_diacritizer_now(diac)   # 2.2: set_diacritizer loads on a thread of its own
        import re
        for line in lines():
            if what == "split":
                out = [[bool(a), b] for a, b in ns["_split_by_script"](line)]
            elif what == "sentences":
                out = ns["_sentences"](line) if limit is None else ns["_sentences"](line, limit=limit)
            elif what == "neural_pieces":
                out = ns["_neural_pieces"](line, 400 if limit is None else limit)
            elif what == "latin":
                out = ap.latin_to_arabic(line)
            elif what == "sentence_groups":
                out = ns["_sentence_groups"](line)
            elif what == "engine_tidy":
                out = ns["_engine_tidy"](line)
            elif what == "say":
                out = ns["_engine_tidy"](line)
                if out.strip():
                    out = re.sub("^(\\s*)\u0671", "\\1\u0627", out)
            elif what == "en":
                out = ns["_en"](line)
            elif what == "en_homographs":
                out = ns["_en"](line, homographs=True)
            elif what == "en_bilingual":
                out = ns["_en_bilingual"](line)
            elif what == "en_spell_vowelless":
                out = ns["_en_spell_vowelless"](line)
            elif what == "en_bilingual_breaks":
                out = ns["_en_bilingual_breaks"](line)
            elif what == "en_letters":
                out = " ".join(ns["_EN_LETTERS"].get(c.lower(), c) for c in line if not c.isspace())
            elif what == "fr":
                out = ns["_fr"](line)
            elif what == "fr_letter":
                from fasih_ref import fr_prep
                out = fr_prep.letter_name(line.strip()) if len(line.strip()) == 1 else None
            elif what == "bilingual":
                new = ap.process(line)
                out = [[bool(a), b if a else ns["_en_bilingual"](b)] for a, b in ns["_split_by_script"](new)]
            elif what == "en_us":
                out = ns["_en"](line, homographs=True, day_first=False)
            elif what == "caps_words":
                out = ns["_caps_words"](line)
            elif what in ("attach_lone_numbers", "attach_lone_numbers_arabic_first"):
                cmd = ns["CharacterModeCommand"]
                seq = [cmd(True) if p == "<char on>" else cmd(False) if p == "<char off>" else p for p in line.split("\t")]
                got = ns["_attach_lone_numbers"](seq, arabic_first=what.endswith("arabic_first"))
                out = [("<char on>" if x.state else "<char off>") if isinstance(x, cmd) else x for x in got]
            elif what == "fallback_ssml":
                out = ns["_fallback_ssml"](line)
            else:
                raise SystemExit("unknown driver helper " + what)
            emit({"in": line, "out": out})
    else:
        print(__doc__)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
