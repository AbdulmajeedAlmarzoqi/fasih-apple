"""Writes App/Fasih/Localizable.xcstrings (English source, Arabic translations, with plural
variations for strings that hold a count) and App/Fasih/InfoPlist.xcstrings from
Tools/l10n/arabic.py.
usage: make_catalog.py [keys.json]  (keys.json: the build's extracted keys, to report gaps)"""
import json, os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from arabic import AR, EN_PLURALS

ROOT = os.path.dirname(os.path.dirname(HERE))
ARABIC_FORMS = ("zero", "one", "two", "few", "many", "other")


def unit(value):
    return {"stringUnit": {"state": "translated", "value": value}}


def plural(forms, order):
    return {"variations": {"plural": {f: unit(forms[f]) for f in order if f in forms}}}


strings = {}
for key in sorted(AR):
    value = AR[key]
    entry = {"localizations": {}}
    if isinstance(value, dict):
        missing = [f for f in ARABIC_FORMS if f not in value]
        if missing:
            sys.exit(f"{key!r}: missing Arabic plural forms {missing}")
        entry["localizations"]["ar"] = plural(value, ARABIC_FORMS)
        if key in EN_PLURALS:
            entry["localizations"]["en"] = plural(EN_PLURALS[key], ("one", "other"))
    else:
        entry["localizations"]["ar"] = unit(value)
    strings[key] = entry

cat = {"sourceLanguage": "en", "strings": strings, "version": "1.0"}
out = os.path.join(ROOT, "App", "Fasih", "Localizable.xcstrings")
json.dump(cat, open(out, "w", encoding="utf-8"), ensure_ascii=False, indent=2)

info_values = {
    "CFBundleDisplayName": ("Fasih", "فصيح"),
    "CFBundleName": ("Fasih", "فصيح"),
    "NSHumanReadableCopyright": ("© Riad Assoum and contributors. Fasih for iPhone, iPad and Mac by Abdulmajeed Almarzoqi. Licensed under GPL-3.0.",
                                 "حقوق النشر © Riad Assoum والمساهمون. فصيح لأجهزة iPhone وiPad وMac من تطوير Abdulmajeed Almarzoqi. مرخَّص بموجب GPL-3.0."),
}
info = {"sourceLanguage": "en", "version": "1.0", "strings": {
    k: {"extractionState": "manual", "localizations": {"en": unit(en), "ar": unit(ar)}}
    for k, (en, ar) in info_values.items()}}
json.dump(info, open(os.path.join(ROOT, "App", "Fasih", "InfoPlist.xcstrings"), "w", encoding="utf-8"),
          ensure_ascii=False, indent=2)

if len(sys.argv) > 1:
    keys = json.load(open(sys.argv[1], encoding="utf-8"))
    missing = [k for k in keys if k not in AR]
    unused = [k for k in AR if k not in keys]
    print("missing translations:", missing)
    print("unused translations:", unused)
print("wrote", len(strings), "strings")
