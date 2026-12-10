# Trainer reference

The native voice trainer (`Sources/FasihTrainer`, `Sources/CTrainer`) is checked stage by stage against the original
trainer of [riadassoum/Fasih](https://github.com/riadassoum/Fasih) (`addon_src/trainer/pipeline_py.py` and the
scripts it runs), on the same recordings.

1. `setup.sh RHVOICE_REPO` makes the original's Python environment (the versions of its `runtime.json`) with uv,
   and builds RHVoice's label maker against this project's engine.
2. A corpus: `metadata.csv` (`id|text`) and `wavs/`. Without recordings of your own, the opt-in
   `TrainingCorpusTests` (FasihEngineTests) speaks lines of Fasih's recording script with a bundled voice:
   `FASIH_MAKE_CORPUS=OUT FASIH_CORPUS_SCRIPT=…/tools/arabic_script/Fasih-Arabic-Corpus.txt swift test --filter TrainingCorpusTests`.
3. `build/venv/bin/python make_reference.py CORPUS OUT 1 Arabic female` runs the original's shared stages (prepare,
   corpus, labels, features, alignment, aligned labels). One worker keeps the original's sums in a fixed order.
4. `FASIH_TRAIN_CORPUS=CORPUS FASIH_TRAIN_REF=OUT/train swift test -c release --filter ReferenceTests`.

What matches: the prepared recordings and `text.tsv`, the labels, F0, the 31 mel-cepstra and the band
aperiodicities bit for bit; the 40 mel-cepstra to the last bit but one value in millions (the FFT); the alignment,
its files and the aligned labels byte for byte. Differences by design: recordings not at 24 kHz go through Core
Audio's best sample-rate converter instead of soxr's (about 72 dB apart), and 16-bit samples are rounded to the
nearest where some libsndfile builds floor them (one step at most, only when a recording's gain is lowered).
