"""Refresh the Apple port's lookup tables from Fasih's Tiny-voca driver (without running NVDA)."""
import ast
import json
import pathlib
import shutil
import sys

root = pathlib.Path(__file__).resolve().parents[2]
src = root.parent / "upstream/Fasih/addon_src/synthDrivers/fasih"
out = root / "Sources/FasihTinyVoca/Data"
sys.path.insert(0, str(src))
sys.dont_write_bytecode = True
import tinyvoca_text as tt

for suffix in ("arz.dat", "apc.dat", "msa.dat", "catalog.json", "dialects.json", "zh.json"):
    shutil.copyfile(src / ("tinyvoca_" + suffix), out / ("tinyvoca_" + suffix))

rules = dict(near=tt._NEAR, lang=tt.LANG_SOUNDS, uz=tt._UZ, cyr=tt._UZ_CYR, cons=tt.CONS,
             hidden=tt._HIDDEN, silent=tt._SILENT, joined=tt._JOINED,
             same={chr(k): v or "" for k, v in tt._SAME.items()}, everyday=sorted(tt._EVERYDAY_Q),
             rootH=sorted(tt._ROOT_H), keepAn=sorted(tt._AN_KEPT), saId=tt._SAID,
             latin=tt._LATIN_RUN.pattern, french=tt._FRENCH.pattern, tokens=tt._TOKENS.pattern,
             nothing=tt._NOTHING.pattern, word=tt._WORD.pattern, arabicWord=tt._AWORD.pattern)
(out / "tinyvoca_rules.json").write_text(json.dumps(rules, ensure_ascii=False, sort_keys=True, indent=2) + "\n")


# The upstream review list excludes unrelated architectures, forks and duplicates.
plugin = ast.parse((src.parents[1] / "globalPlugins/fasihVoices.py").read_text())
reviewed = next(ast.literal_eval(node.value) for node in plugin.body
                if isinstance(node, ast.Assign) and getattr(node.targets[0], "id", "") == "_TV_REVIEWED")
(out / "tinyvoca_reviewed.json").write_text(json.dumps(sorted(reviewed), indent=2) + "\n")

# Model labels and speaking styles, as translated in the three upstream catalogs.
import re
catalog = json.loads((src / "tinyvoca_catalog.json").read_text())["models"]
labels = {m["title"] for m in catalog}
styles = {v["style"] for m in catalog for v in m["voices"] if v["style"].isalpha()}
display = {"second":"second voice", "third":"third voice", "anger":"angry",
           "fear":"afraid", "surprise":"surprised", "disgust":"disgusted"}
names = {}
for code in ("en", "ar", "fr"):
    translations = {}
    if code != "en":
        po = (src.parents[1] / "locale" / code / "LC_MESSAGES/nvda.po").read_text()
        translations = dict(re.findall(r'^msgid "([^"]+)"\nmsgstr "([^"]+)"', po, re.M))
    names[code] = {}
    for key in sorted(labels | styles):
        text = display.get(key, key)
        names[code][key] = translations.get(text, text)
(out / "tinyvoca_names.json").write_text(json.dumps(names, ensure_ascii=False, indent=2) + "\n")
