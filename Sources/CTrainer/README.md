# CTrainer

The numerical work of Fasih's voice trainer, in C++ with Accelerate, for the Mac app's native trainer (FasihTrainer).
The original trainer ([riadassoum/Fasih](https://github.com/riadassoum/Fasih), `scripts/`, `unit/` and
`addon_src/trainer/`, by Riad Assoum, GPL-3.0) runs these steps in Python with numpy, numba and pyworld. Each
function here names the script it follows and gives the same results. Where the original's results depend on the
order of floating-point operations, the code keeps numpy's order (`src/numpy_sum.hpp`) and turns off fused
multiply-adds.

| Path | What it is |
|---|---|
| `world/` | WORLD's analysis (Harvest, DIO, StoneMask, CheapTrick, D4C; Masanori Morise, modified BSD: `world/LICENSE-WORLD.txt`) from [mmorise/World](https://github.com/mmorise/World) at `8d79b88b7dd92e8a132996cf74080b2d6f881b98`, the commit pyworld 0.3.5 bundles (the pyworld of the original trainer's `runtime.json`). Its headers are the engine's own (CRHVoice's `rhvoice/src/core/world`, the same commit); WORLD's shared code (common, FFT, MATLAB functions) is compiled once, in CRHVoice. `vendor.sh WORLD_REPO` re-creates the folder and checks the headers. |
| `src/analysis.cpp` | pyworld's calls with its defaults, and `scripts/feats.py`, `feats2.py` and `sptk_lite.py`: mel-cepstra, log F0 and band aperiodicities. |
| `src/numpy_sum.hpp` | numpy's pairwise summation. |
