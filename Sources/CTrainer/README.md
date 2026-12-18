# CTrainer

The numerical work of Fasih's voice trainer, in C++ (with Accelerate and libdispatch), for the Mac app's native trainer (FasihTrainer).
The original trainer ([riadassoum/Fasih](https://github.com/riadassoum/Fasih), `scripts/`, `unit/` and
`addon_src/trainer/`, by Riad Assoum, GPL-3.0) runs these steps in Python with numpy, numba and pyworld. Each
function here names the script it follows and gives the same results. Where the original's results depend on the
order of floating-point operations, the code keeps numpy's order (`src/numpy_sum.hpp`) and turns off fused
multiply-adds.

| Path | What it is |
|---|---|
| `world/` | WORLD's analysis (Harvest, DIO, StoneMask, CheapTrick, D4C; Masanori Morise, modified BSD: `world/LICENSE-WORLD.txt`) from [mmorise/World](https://github.com/mmorise/World) at `8d79b88b7dd92e8a132996cf74080b2d6f881b98`, the commit pyworld 0.3.5 bundles (the pyworld of the original trainer's `runtime.json`). Its headers are the engine's own (CRHVoice's `rhvoice/src/core/world`, the same commit); WORLD's shared code (common, FFT, MATLAB functions) is compiled once, in CRHVoice. `vendor.sh WORLD_REPO` re-creates the folder and checks the headers. |
| `src/analysis.cpp` | pyworld's calls with its defaults, and `scripts/feats.py`, `feats2.py` and `sptk_lite.py`: mel-cepstra (float32 for the features, float64 for the calibration and the postfilter), log F0 and band aperiodicities. |
| `src/numpy_sum.hpp` | numpy's pairwise summation. |
| `src/align.cpp` | `scripts/align.py`: monophone Viterbi training and the final alignment. |
| `src/units.cpp` | `unit/build_units.py`'s numerics: numpy's float16 rounding, and the pitch marks (scipy's zero-phase Butterworth low-pass, its coefficients to the last bit). Ported from NumPy and SciPy (BSD-3-Clause: `licenses/LICENSE-NumPy.txt`, `licenses/LICENSE-SciPy.txt`). |
| `src/tree.cpp` | The models' regression trees: scikit-learn 1.9.1's `DecisionTreeRegressor` (squared error, best splitter, best-first growth) as `unit/build_models.py` fits it, bit for bit, including where scikit-learn's arm64 build fuses multiply-adds. Ported from scikit-learn (BSD-3-Clause: `licenses/LICENSE-scikit-learn.txt`). |
| `src/numpy_random.cpp` | `np.random.default_rng(1).choice(...)`, the units the models learn from: SeedSequence, PCG64 and Generator.choice. Ported from NumPy (BSD-3-Clause: `licenses/LICENSE-NumPy.txt`) and PCG (MIT: `licenses/LICENSE-PCG64.md`). |
| `src/encode.cpp` | `unit/src/us_encode.cpp` (`fasih-us-encode`): the recordings as Opus (libopus from COpus), each recording on its own core. |
| `src/kmeans.cpp` | k-means for the pack's quantized unit table; the original uses scikit-learn's MiniBatchKMeans on random batches, this the full-batch algorithm (as accurate or more). |
| `src/hts.cpp` | Compact voices: `scripts/train.py`'s statistics (per state of every phone, the pitch contour cleaned on request), its MDL decision-tree clustering (numpy's order of sums, BLAS for the question totals as numpy calls it) and the realignment with the tied spectrum models. |
