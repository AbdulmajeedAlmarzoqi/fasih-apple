"""Writes App/Fasih/Localizable.xcstrings (English source, Arabic translations) and
App/Fasih/InfoPlist.xcstrings from Tools/l10n/arabic.py.
usage: make_catalog.py [keys.json]  (keys.json: the build's extracted keys, to report gaps)"""
import json, os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from arabic import AR
ROOT = os.path.dirname(os.path.dirname(HERE))
strings = {}
for k in sorted(AR):
    strings[k] = {"localizations": {"ar": {"stringUnit": {"state": "translated", "value": AR[k]}}}}
cat = {"sourceLanguage": "en", "strings": strings, "version": "1.0"}
out = os.path.join(ROOT, "App", "Fasih", "Localizable.xcstrings")
json.dump(cat, open(out, "w", encoding="utf-8"), ensure_ascii=False, indent=2)
info = {"sourceLanguage": "en", "version": "1.0", "strings": {
    "CFBundleDisplayName": {"extractionState": "manual", "localizations": {
        "en": {"stringUnit": {"state": "translated", "value": "Fasih"}},
        "ar": {"stringUnit": {"state": "translated", "value": "فصيح"}}}},
    "CFBundleName": {"extractionState": "manual", "localizations": {
        "en": {"stringUnit": {"state": "translated", "value": "Fasih"}},
        "ar": {"stringUnit": {"state": "translated", "value": "فصيح"}}}},
}}
json.dump(info, open(os.path.join(ROOT, "App", "Fasih", "InfoPlist.xcstrings"), "w", encoding="utf-8"), ensure_ascii=False, indent=2)
if len(sys.argv) > 1:
    keys = json.load(open(sys.argv[1], encoding="utf-8"))
    missing = [k for k in keys if k not in AR]
    print("missing translations:", missing)
print("wrote", len(strings), "strings")
