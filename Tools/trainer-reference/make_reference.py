"""Reference outputs of the original trainer's shared stages (prepare, corpus, labels, features, alignment, full
labels) for the native port's parity checks. usage: make_reference.py CORPUS OUT [workers] [lang] [gender]"""
import os, subprocess, sys, time, json

UP = os.environ.get("FASIH_UPSTREAM", os.path.abspath(os.path.join(os.path.dirname(__file__), "../../../upstream/Fasih")))
APP = os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
BIN = os.path.join(os.path.dirname(os.path.abspath(__file__)), "build", "bin")
sys.path.insert(0, os.path.join(UP, "addon_src", "trainer"))
import pipeline_py as P  # noqa: E402

CORPUS, OUT = sys.argv[1], sys.argv[2]
W = int(sys.argv[3]) if len(sys.argv) > 3 else 8
LANG = sys.argv[4] if len(sys.argv) > 4 else "Arabic"
GENDER = sys.argv[5] if len(sys.argv) > 5 else "female"
os.makedirs(OUT, exist_ok=True)
LOG = open(os.path.join(OUT, "log.txt"), "a")
times = {}


def run(cmd, env=None, cwd=None, parallel=False, quiet=False):
    cmds = cmd if parallel else [cmd]
    e = dict(os.environ)
    e.update(env or {})
    procs = [subprocess.Popen(c, env=e, cwd=cwd, stdout=LOG, stderr=subprocess.STDOUT) for c in cmds]
    codes = [p.wait() for p in procs]
    if any(codes):
        raise RuntimeError("%s failed: %s" % (cmds, codes))


def timed(name, f, *a, **k):
    t = time.time()
    r = f(*a, **k)
    times[name] = round(time.time() - t, 2)
    print(name, times[name], "s", flush=True)
    return r


# 1. the trainer's prepare step (job.py _convert): trim to 0.25 s of silence, 24 kHz, peak 0.99
def convert(args):
    import numpy as np, soundfile as sf, soxr
    src, out = args
    x, sr = sf.read(src, dtype="float32", always_2d=True)
    x = x.mean(1)
    thr = max(1e-4, float(np.abs(x).max()) * 0.02)
    loud = np.flatnonzero(np.abs(x) > thr)
    if len(loud):
        pad = int(0.25 * sr)
        x = x[max(0, loud[0] - pad):loud[-1] + pad]
    if sr != 24000:
        x = soxr.resample(x, sr, 24000, "VHQ")
    peak = float(np.abs(x).max()) or 1.0
    if peak > 0.99:
        x = x * (0.99 / peak)
    sf.write(out, x, 24000, subtype="PCM_16")
    return len(x) / 24000.0


def prepare():
    from concurrent.futures import ProcessPoolExecutor
    SRC = os.path.join(OUT, "src")
    os.makedirs(os.path.join(SRC, "wavs"), exist_ok=True)
    rows = [l.rstrip("\n").split("|", 1) for l in open(os.path.join(CORPUS, "metadata.csv"), encoding="utf-8") if "|" in l]
    with ProcessPoolExecutor(W) as ex:
        durs = list(ex.map(convert, [(os.path.join(CORPUS, "wavs", i + ".wav"), os.path.join(SRC, "wavs", i + ".wav")) for i, _ in rows]))
    with open(os.path.join(SRC, "metadata.csv"), "w", encoding="utf-8") as f:
        for (i, t), d in zip(rows, durs):
            if 0.3 <= d <= 40:
                f.write("%s|%s\n" % (i, " ".join(t.split())))
    return SRC


if __name__ == "__main__":
    f0 = {"RHV_F0_MIN": "60", "RHV_F0_MAX": "300"} if GENDER == "male" else {"RHV_F0_MIN": "90", "RHV_F0_MAX": "450"}
    c = P.Ctx(UP, os.path.join(APP, "Resources", "FasihData", "languages"), os.path.join(BIN, "RHVoice-make-hts-labels"),
              BIN, None, run, W, LANG, GENDER, env=f0, stage=lambda s: print("  stage:", s, flush=True))
    SRC = timed("prepare", prepare)
    R = os.path.join(OUT, "train")
    P.make_root(c, R)
    timed("corpus", P.corpus, c, SRC, R)
    timed("labels", P.labels, c, R)
    N = P.n_ids(R)
    timed("features", P.split_runs, c, "scripts/feats.py", "work/feat", N, R)
    timed("features40", P.split_runs, c, "scripts/feats2.py", "work/feat2", N, R)
    timed("alignment", P.align, c, R, workers=W)
    json.dump(times, open(os.path.join(OUT, "times.json"), "w"), indent=1)
    print("done", times)
