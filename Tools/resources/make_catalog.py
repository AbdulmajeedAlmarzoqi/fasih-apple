"""Writes FasihData/catalog.json: the voices bundled with the app, and a snapshot of the
voice packs Fasih publishes (its "voices" release, voices.json) for when the app is offline.
usage: make_catalog.py FASIH_REPO OUT_DIR BUNDLED_NAMES..."""
import json
import os
import sys
import urllib.request

repo, out, names = sys.argv[1], sys.argv[2], sys.argv[3:]
DESCRIPTIONS = {
    "Aseel": ("أصيل", "male", "A male voice trained by PlanetBlindTech with Fasih's recipe, on about 12 hours made from the voice of Mr. Aseel Bashir, with his consent. The default voice."),
    "Riad": ("رياض", "male", "Riad Assoum's own voice: about 3.5 hours generated from a clip of his voice with SILMA TTS (Apache-2.0), trained like the other voices."),
    "Elise": ("إليز", "female", "A young female French voice, the first French voice for RHVoice, trained on the SIWIS French Speech Synthesis Database (CC BY 4.0). Fasih's voice for French text."),
    "Bdl": ("بي دي إل", "male", "RHVoice's English voice Bdl (CMU ARCTIC), matched to Aseel's loudness. Fasih's voice for English text."),
}
LANG = {"Elise": "fr", "Bdl": "en"}
bundled = []
for n in names + ["Bdl"]:
    ar, gender, desc = DESCRIPTIONS[n]
    bundled.append({"id": n.lower(), "name": n, "name_ar": ar, "gender": gender, "language": LANG.get(n, "ar"),
                    "description": desc, "bundled": True})
# the published list first (Fasih 2.0's has premium voices, Arabic descriptions and online samples),
# else a local copy of the release assets
packs = None
local = os.path.join(repo, "..", "Fasih-release-assets", "voice-packs", "voices.json")
try:
    with urllib.request.urlopen("https://github.com/riadassoum/Fasih/releases/download/voices/voices.json", timeout=20) as r:
        packs = json.load(r)
except Exception:
    packs = json.load(open(local, encoding="utf-8")) if os.path.exists(local) else {"version": 1, "voices": []}
samples = {os.path.splitext(f)[0] for f in os.listdir(os.path.join(out, "samples"))}
for v in packs["voices"]:
    # Fasih 2.2's language packs (German, Norwegian, Turkish) keep the language they hold, and are not voices
    if v.get("kind") == "language":
        continue
    # the language as Fasih publishes it ("English", "French", "ArabicEnglish", or none for an Arabic voice), read by the
    # app as it reads the published list (VoicePack.assumedLanguage), so a voice is in the same language offline
    v["sample"] = v["name"] in samples
json.dump({"bundled": bundled, "packs": packs}, open(os.path.join(out, "catalog.json"), "w", encoding="utf-8"),
          ensure_ascii=False, indent=1)
print("catalog:", len(bundled), "bundled,", len(packs["voices"]), "packs")
