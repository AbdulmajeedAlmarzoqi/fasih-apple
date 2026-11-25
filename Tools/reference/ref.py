"""Run Fasih's original Python text pipeline (built by build_reference.sh) outside NVDA.

Used to make the golden files the Swift port is tested against.

  ref.py process [--diacritizer rawi|shams] [--opt key=value ...] [--char] < lines.txt
      one JSON object per input line: {"in": ..., "out": ...}; arabic_pipeline.process()
  ref.py call module.function < lines.txt
      calls one function of the pipeline on each line, e.g. arabic.ar_prep.mark_wasl,
      pbt.pbt_textnorm.normalize_presentation_forms, arabic.ar_textnorm.normalize
  ref.py driver split|sentences|latin < lines.txt
      the driver's own helpers (script split, sentence split, Latin transliteration)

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
    """The helper functions the patched NVDA driver defines (script split, sentences)."""
    import re
    import subprocess
    import tempfile
    import types
    import unicodedata
    upstream = os.environ.get("FASIH_UPSTREAM", os.path.join(HERE, "..", "..", "..", "upstream", "Fasih"))
    with tempfile.TemporaryDirectory() as tmp:
        out = os.path.join(tmp, "d.py")
        subprocess.run([sys.executable, os.path.join(upstream, "addon_src", "patch_driver.py"),
                        os.path.join(upstream, "third_party", "rhvoice-nvda-driver", "__init__.py"), out],
                       check=True, stdout=subprocess.DEVNULL)
        src = open(out, encoding="utf-8").read()
    a = src.index("_AR_RANGES = ")
    b = src.index("class SynthDriver(SynthDriver):", a)
    ns = {"unicodedata": unicodedata, "re": re, "_": lambda t: t, "os": os,
          "threading": __import__("threading"), "log": types.SimpleNamespace(error=print)}
    exec(src[a:b], ns)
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
        while args:
            a = args.pop(0)
            if a == "--diacritizer":
                diac = args.pop(0)
            elif a == "--char":
                char = True
            elif a == "--opt":
                k, _, v = args.pop(0).partition("=")
                ap.options[k] = {"true": True, "false": False}.get(v.lower(), v)
        ap.options["diacritizer"] = diac
        ap.init_dictionaries(CONFIG)
        ap._boot()
        ap.set_diacritizer(diac)
        for line in lines():
            emit({"in": line, "out": ap.process(line, diacritize=not char)})
    elif cmd == "call":
        mod, _, fn = args.pop(0).rpartition(".")
        diac = args.pop(1) if len(args) > 1 and args[0] == "--diacritizer" else "rawi"
        ap.options["diacritizer"] = diac
        ap.init_dictionaries(CONFIG)
        ap._boot()
        ap.set_diacritizer(diac)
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
        ns = _driver_ns()
        for line in lines():
            if what == "split":
                out = [[bool(a), b] for a, b in ns["_split_by_script"](line)]
            elif what == "sentences":
                out = ns["_sentences"](line)
            elif what == "latin":
                out = ap.latin_to_arabic(line)
            else:
                raise SystemExit("unknown driver helper " + what)
            emit({"in": line, "out": out})
    else:
        print(__doc__)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
