#!/usr/bin/env python3
"""Writes Sources/FasihPhonon/PhononCatalogData.swift: the Phonon models the app offers, pinned (each release asset's
size and SHA-256, its bundle.json's SHA-256 and export stamp, its languages and voices), and the part of Gradium's
voice catalogue (voices.jsonl) the app keeps for them (name, language, locale, gender).

usage: python3 -I Tools/phonon/make_catalog.py <coreml folder: one bundle folder per model, and voices.jsonl>
                                               <folder of the zips: <bundle>.zip> <output .swift>

The zips are the release assets of this project's `phonon-voices` release, one per bundle folder, named after it.
Run it again whenever a bundle is exported or zipped again; FasihPhononTests' CatalogTests check the result against the
same folders (FASIH_PHONON_BUNDLES).
"""
import hashlib
import json
import os
import sys

# The key each bundle is installed under (PhononStore.key(forBundle:)): its language, or "base" for the multilingual
# model, upstream's name for it.
ORDER = ["ar", "base", "de", "es", "fi", "fr", "hi", "it", "ja", "ko", "nl", "no", "pl", "pt", "sv"]
# Upstream's order of the Arabic voices (README, "Phonon voices"): the men, then the women.
ARABIC_ORDER = ["Bilal", "Ammar", "Suhaib", "Asma", "Zainab", "Tala"]
# What a model takes once compiled for the device and its .mlpackage folders removed, over its files: the compiled
# models are a little larger than the packages (measured on the Arabic bundle, 129,153,360 bytes installed).
COMPILED_OVERHEAD = 2_401_215


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def swift_string(s):
    return json.dumps(s, ensure_ascii=False)


def main():
    coreml, zips, out = sys.argv[1:4]
    models = []
    for name in sorted(os.listdir(coreml)):
        folder = os.path.join(coreml, name)
        manifest_path = os.path.join(folder, "bundle.json")
        if not os.path.isfile(manifest_path):
            continue
        with open(manifest_path, "rb") as f:
            raw = f.read()
        m = json.loads(raw)
        langs = m["languages"]
        key = langs[0] if len(langs) == 1 else "base"
        voices = [v for v in m["voices"] if v.lower() not in ("default", "default-voice")]
        if key == "ar":
            assert sorted(voices) == sorted(ARABIC_ORDER), voices
            voices = ARABIC_ORDER
        zip_path = os.path.join(zips, name + ".zip")
        unpacked = sum(f["size"] for f in m["files"]) + len(raw)
        models.append({
            "key": key, "bundle": name, "languages": langs, "voices": voices,
            "size": os.path.getsize(zip_path), "sha256": sha256(zip_path),
            "bundle_sha256": hashlib.sha256(raw).hexdigest(), "built": m["built"],
            "unpacked": unpacked, "installed": unpacked + COMPILED_OVERHEAD,
        })
    models.sort(key=lambda x: ORDER.index(x["key"]))
    wanted = {v for x in models for v in x["voices"]}
    catalogue = []
    with open(os.path.join(coreml, "voices.jsonl"), encoding="utf-8") as f:
        for line in f:
            if not line.strip():
                continue
            o = json.loads(line)
            if o.get("name") not in wanted:
                continue
            entry = {k: o[k] for k in ("name", "language", "locale", "gender") if o.get(k) is not None}
            catalogue.append(json.dumps(entry, ensure_ascii=False, separators=(",", ":")))
    missing = wanted - {json.loads(c)["name"] for c in catalogue}
    assert not missing, missing

    lines = [
        "// Made by Tools/phonon/make_catalog.py from the Core ML bundles and their release assets: do not edit.",
        "import Foundation",
        "",
        "extension PhononCatalog {",
        "    /// The models of the `phonon-voices` release, the Arabic one first.",
        "    public static let models: [PhononCatalogModel] = [",
    ]
    for x in models:
        lines += [
            "        PhononCatalogModel(",
            f"            key: {swift_string(x['key'])}, bundleName: {swift_string(x['bundle'])},",
            f"            languages: [{', '.join(swift_string(l) for l in x['languages'])}],",
        ]
        voices = [swift_string(v) for v in x["voices"]]
        row, rows = [], []
        for v in voices:
            if sum(len(s) + 2 for s in row) + len(v) > 100:
                rows.append(", ".join(row))
                row = []
            row.append(v)
        rows.append(", ".join(row))
        if len(rows) == 1:
            lines.append(f"            voices: [{rows[0]}],")
        else:
            lines.append("            voices: [")
            lines += [f"                {r}," for r in rows]
            lines.append("            ],")
        lines += [
            f"            size: {x['size']:_}, sha256: {swift_string(x['sha256'])},",
            f"            bundleSHA256: {swift_string(x['bundle_sha256'])},",
            f"            built: {x['built']}, unpackedSize: {x['unpacked']:_}, installedSize: {x['installed']:_}),",
        ]
    lines += [
        "    ]",
        "",
        "    /// Gradium's voice catalogue (voices.jsonl of gradium/phonon-voices) for the voices of these models: each voice's",
        "    /// name, language, locale and gender (none for its character voices), as `PhononStore.details(fromCatalog:)` reads it.",
        "    public static let voiceCatalogue = #\"\"\"",
    ]
    lines += catalogue
    lines += ["\"\"\"#", "}", ""]
    with open(out, "w", encoding="utf-8") as f:
        f.write("\n".join(lines))
    print(f"{len(models)} models, {len(catalogue)} voices -> {out}")


if __name__ == "__main__":
    main()
