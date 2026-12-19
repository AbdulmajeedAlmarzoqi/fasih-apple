#!/usr/bin/env python3
"""Writes Sources/FasihPhononImport: the speaker projection of each Phonon model the app offers, with which the app makes
a user's voice file into that model's voice (PhononProjection), and PhononProjectionData.swift, which pins them.

A projection is one tensor of the model's checkpoint, `flow_lm.condition_provider.conditioners.speaker_wavs.output_proj.
weight` (BF16, [512, 512]), copied byte for byte: Gradium's Core ML export leaves it out (it projects the voices it is
given once, and writes the result), so the checkpoints are needed here and nowhere else.

usage: python3 -I Tools/phonon/make_projections.py <folder of the checkpoints and bundles> <Sources/FasihPhononImport>

The folder holds phonon-40m-ar-checkpoint, packs/<language>/phonon-40m-<language>-checkpoint, packs/base/unpacked/model
(the multilingual model) and coreml/<bundle> (the bundles PhononCatalog pins). Run it again when a bundle is exported from
another checkpoint. VoiceFileTests check that each projection makes the bundle's own voices, bit for bit.
"""
import hashlib
import json
import os
import struct
import sys

TENSOR = "flow_lm.condition_provider.conditioners.speaker_wavs.output_proj.weight"
SIDE = 512
# as PhononCatalogData.swift orders the models
KEYS = ["ar", "base", "fi", "hi", "it", "ja", "ko", "nl", "no", "pl", "sv"]


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def tensor(path, name):
    """The bytes of a safetensors file's tensor, which must be BF16 and SIDE x SIDE."""
    with open(path, "rb") as f:
        n = struct.unpack("<Q", f.read(8))[0]
        entry = json.loads(f.read(n))[name]
        assert entry["dtype"] == "BF16" and entry["shape"] == [SIDE, SIDE], entry
        start, end = entry["data_offsets"]
        assert end - start == SIDE * SIDE * 2, entry
        f.seek(8 + n + start)
        return f.read(end - start)


def main():
    root, out = sys.argv[1:3]
    folder = os.path.join(out, "projections")
    os.makedirs(folder, exist_ok=True)
    rows, table, licences = [], [], set()
    for key in KEYS:
        checkpoint = {"ar": "phonon-40m-ar-checkpoint", "base": "packs/base/unpacked/model"}.get(
            key, f"packs/{key}/phonon-40m-{key}-checkpoint")
        checkpoint = os.path.join(root, checkpoint)
        bundle = os.path.join(root, "coreml", f"phonon-40m-{'multilingual' if key == 'base' else key}-coreml")
        weights = os.path.join(checkpoint, "model.safetensors")
        data = tensor(weights, TENSOR)
        with open(os.path.join(folder, key + ".bf16"), "wb") as f:
            f.write(data)
        with open(os.path.join(checkpoint, "config.json"), encoding="utf-8") as f:
            config = json.load(f)
        with open(os.path.join(bundle, "source.json"), encoding="utf-8") as f:
            source = json.load(f)["model"].removeprefix("hf://")
        with open(os.path.join(bundle, "LICENSE-model.txt"), "rb") as f:
            licences.add(f.read())
        model_ext = f"{config['model_id']['sig']}@{config['model_id']['epoch']}"
        digest, checkpoint_digest = hashlib.sha256(data).hexdigest(), sha256(weights)
        rows += [
            "        PhononProjection(",
            f"            key: {json.dumps(key)}, sha256: {json.dumps(digest)},",
            f"            bundleSHA256: {json.dumps(sha256(os.path.join(bundle, 'bundle.json')))},",
            f"            modelExt: {json.dumps(model_ext)}, "
            f"embeddingsExt: [{', '.join(json.dumps(e) for e in config['embeddings_ext'])}]),",
        ]
        table.append(f"| `{key}.bf16` | {source} | `{checkpoint_digest}` | `{digest}` |")
    # the multilingual model's copy has four lines in front that name the model: the licence itself is the same text
    licence = min(licences, key=len)
    assert all(text.endswith(licence) for text in licences), "the models' licence texts differ"
    with open(os.path.join(folder, "LICENSE-model.txt"), "wb") as f:
        f.write(licence)
    with open(os.path.join(out, "PhononProjectionData.swift"), "w", encoding="utf-8") as f:
        f.write("\n".join([
            "// Made by Tools/phonon/make_projections.py from the models' checkpoints and bundles: do not edit.",
            "",
            "extension PhononProjection {",
            "    /// The projections the app ships, one for each model of `PhononCatalog`.",
            "    public static let all: [PhononProjection] = [",
            *rows,
            "    ]",
            "}",
            "",
        ]))
    with open(os.path.join(folder, "NOTICE.md"), "w", encoding="utf-8") as f:
        f.write(f"""# The Phonon models' speaker projections

By Gradium, under Creative Commons Attribution-NonCommercial 4.0 International (`LICENSE-model.txt`,
https://creativecommons.org/licenses/by-nc/4.0/): **for noncommercial use only**, as the Phonon models they are part of.

Each file is one tensor of one of Gradium's Phonon models, `{TENSOR}`
(BF16, little-endian, [{SIDE}, {SIDE}]), copied byte for byte and otherwise unchanged: what turns a voice as Gradium
publishes it, or makes it in Gradium Studio, into that model's voice. Gradium's Core ML export of the models, which Fasih
downloads, leaves this tensor out, so the app carries it to add a voice from a file. Only the app does; the speech
extension has no copy.

Made by `Tools/phonon/make_projections.py` from the checkpoints the app's Core ML bundles were exported from. The
multilingual model's checkpoint (`base.bf16`) is the copy in OnjLouis's Phonon add-on for NVDA, which holds Gradium's
tensors saved in another order.

| File | Model | SHA-256 of its model.safetensors | SHA-256 of the file |
|---|---|---|---|
""" + "\n".join(table) + "\n")
    print(f"{len(KEYS)} projections, {len(KEYS) * SIDE * SIDE * 2} bytes -> {folder}")


if __name__ == "__main__":
    main()
