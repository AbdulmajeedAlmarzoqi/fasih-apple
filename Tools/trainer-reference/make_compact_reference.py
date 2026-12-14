"""Reference outputs of the original trainer's compact stages (statistics, trees, realignment, calibration, the
final trees, the voice and its variants, the modulation postfilter), from a training root whose shared stages
make_reference.py made. The engine library for calibration is this project's engine (setup.sh builds it).
usage: make_compact_reference.py SHARED_ROOT OUT [workers] [lang] [gender] [name]
SHARED_ROOT is make_reference.py's OUT/train; it is copied to OUT/train first. The voice lands in OUT/voice/NAME."""
import os, shutil, subprocess, sys, time, json

HERE = os.path.dirname(os.path.abspath(__file__))
UP = os.environ.get("FASIH_UPSTREAM", os.path.abspath(os.path.join(HERE, "../../../upstream/Fasih")))
APP = os.path.abspath(os.path.join(HERE, "../.."))
BIN = os.path.join(HERE, "build", "bin")
sys.path.insert(0, os.path.join(UP, "addon_src", "trainer"))
import pipeline_py as P  # noqa: E402

SHARED, OUT = sys.argv[1], sys.argv[2]
W = int(sys.argv[3]) if len(sys.argv) > 3 else 8
LANG = sys.argv[4] if len(sys.argv) > 4 else "Arabic"
GENDER = sys.argv[5] if len(sys.argv) > 5 else "female"
NAME = sys.argv[6] if len(sys.argv) > 6 else "Test"
os.makedirs(OUT, exist_ok=True)
LOG = open(os.path.join(OUT, "log.txt"), "a")


def run(cmd, env=None, cwd=None, parallel=False, quiet=False):
    cmds = cmd if parallel else [cmd]
    e = dict(os.environ)
    e.update(env or {})
    t = time.time()
    procs = [subprocess.Popen(c, env=e, cwd=cwd, stdout=LOG, stderr=subprocess.STDOUT) for c in cmds]
    codes = [p.wait() for p in procs]
    LOG.write("## %.1f s: %s\n" % (time.time() - t, " ".join(cmds[0][1:3]) if cmds else ""))
    LOG.flush()
    if any(codes):
        raise RuntimeError("%s failed: %s" % (cmds, codes))


R = os.path.join(OUT, "train")
if not os.path.exists(R):
    shutil.copytree(SHARED, R, symlinks=True)
    # the shared stages' features are deleted at the end of a compact training: keep a copy for the native checks
f0 = {"RHV_F0_MIN": "60", "RHV_F0_MAX": "300"} if GENDER == "male" else {"RHV_F0_MIN": "90", "RHV_F0_MAX": "450"}
c = P.Ctx(UP, os.path.join(APP, "Resources", "FasihData", "languages"), os.path.join(BIN, "RHVoice-make-hts-labels"),
          BIN, os.path.join(BIN, "libRHVoice.dylib"), run, W, LANG, GENDER, env=f0,
          stage=lambda s: (print("  stage:", s, flush=True), LOG.write("## stage: %s\n" % s), LOG.flush()))
t = time.time()
P.compact(c, NAME, os.path.join(OUT, "src"), OUT)
print("done in %.1f s" % (time.time() - t))
json.dump({"compact": round(time.time() - t, 1)}, open(os.path.join(OUT, "times.json"), "w"))
