#!/usr/bin/env python3
"""Extract Unicode CLDR spoken names for RHVoice, Phonon and Tiny-voca.

Use the CLDR checkout supplied by RHVoice (acd6d88ae4). Keep each language
separate so system speech loads only the language in use. Unicode-3.0.
"""
from pathlib import Path
import json
import shutil
import sys
import xml.etree.ElementTree as ET

cldr, output = map(Path, sys.argv[1:])
languages = """af ar az ba be bg cs da de el en es fa fi fr hi hr hu it ja ka kk ko ky lb mk ms
               nl no pl pt ro ru si sk sq sr sv sw tk tn tr tt uk ur uz zh""".split()
(output / "symbols").mkdir(exist_ok=True)
(output / "licenses").mkdir(exist_ok=True)
shutil.copyfile(cldr / "LICENSE", output / "licenses" / "CLDR.txt")
for code in languages:
    source = cldr / "common" / "annotations" / f"{code}.xml"
    names = {entry.attrib["cp"]: entry.text for entry in ET.parse(source).iter("annotation")
             if entry.get("type") == "tts" and entry.text and entry.text not in ("↑↑↑", "∅∅∅")}
    (output / "symbols" / f"{code}.json").write_text(
        json.dumps(names, ensure_ascii=False, sort_keys=True, separators=(",", ":")) + "\n", encoding="utf-8")
