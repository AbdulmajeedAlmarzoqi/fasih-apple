# Fixes of Fasih's that upstream does not have yet

`build_reference.sh` applies them to the reference pipeline, so the golden files say what the Swift port must give. Remove
one once upstream has it.

- `arabic_pipeline.py.patch`, `ar_prep.py.patch`: a prefix joined to a Latin word, a quotation mark or a bracket (وNVDA،
  و«لا») is not a letter standing alone, and keeps its vowel (riadassoum/Fasih issue 32, found in 26ece60).
