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
5. Premium voices: `build/venv/bin/python make_premium_reference.py OUT/train POUT 8 Arabic female` runs the
   original's premium stages and pruning on that root (the voice in `POUT/train/voice/Test`, before pruning in
   `POUT/unpruned`). For the stage-by-stage tests, the voice folder after each stage (`STAGES/units`, `models`,
   `encoded`): run `unit/build_units.py` (and its `marks`), `unit/build_models.py` and `fasih-us-encode … 48 celt 0`
   on copies, as `make_premium_reference.py` does. Then
   `FASIH_TRAIN_CORPUS=CORPUS FASIH_TRAIN_REF=POUT/train FASIH_TRAIN_PREMIUM_REF=STAGES swift test -c release --filter ReferenceTests`.

What matches: the prepared recordings and `text.tsv`, the labels, F0, the 31 mel-cepstra and the band
aperiodicities bit for bit; the 40 mel-cepstra to the last bit but one value in millions (the FFT); the alignment,
its files and the aligned labels byte for byte. Differences by design: recordings not at 24 kHz go through Core
Audio's best sample-rate converter instead of soxr's (about 72 dB apart), and 16-bit samples are rounded to the
nearest where some libsndfile builds floor them (one step at most, only when a recording's gain is lowered).

Premium voices match byte for byte as well: the unit database, pitch marks, models (the trees and the quality
cost), Opus audio, compaction, pruning, and the finished voice from the recordings. The pack's quantized unit table
is learnt with full-batch k-means where the original uses scikit-learn's MiniBatchKMeans on random batches (its
error is as low or lower), and the level is measured by this project's engine.

Compact voices: `build/venv/bin/python make_compact_reference.py OUT/train COUT 8 Arabic female` runs the original's
compact training on that root (calibration and the postfilter with this project's engine, `build/bin/libRHVoice.dylib`,
which `setup.sh` builds), then `build/venv/bin/python export_trees.py COUT/train/work/train1` (and train2, train2v2,
train2v3, train2v5) exports its trees for comparison. Then
`FASIH_TRAIN_CORPUS=CORPUS FASIH_TRAIN_REF=OUT/train FASIH_TRAIN_COMPACT_REF=COUT swift test -c release --filter ReferenceTests`.
Everything matches byte for byte: the statistics, all the trees, the realignment, voice.data, the variants' patches
and the postfilter's gains; the calibration's variance ratios to a few parts in 10^16 (FFT rounding), which leaves the
voice unchanged.
