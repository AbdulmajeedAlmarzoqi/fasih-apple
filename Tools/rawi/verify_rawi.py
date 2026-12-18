"""Checks CRawi against Fasih's own Rawi engine (addon_src/rawi_host/rawi_native.c, the source of the add-on's
rawi_host.exe) on every line of the given text files, and on groups of 20 lines joined: the same mark classes, and
how close the confidences that Rawi + Barq compares with its 0.75 gate are.

usage: verify_rawi.py librawi.dylib rawi_host rawi_fasih.rawn vocab.json files...
  rawi_host: rawi_native.c built for this Mac, as Tools/reference/build_reference.sh builds it
             (Tools/reference/build/fasih_ref/arabic/lib/rawi_host)
Both get the same character ids (the add-on's encoding: NFD, harakat stripped). Build the dylib with:
  clang -O2 -shared -ISources/CRawi/include Sources/CRawi/rawi.c -framework Accelerate -o librawi.dylib
"""
import ctypes
import json
import re
import struct
import subprocess
import sys
import time
import unicodedata

lib = ctypes.CDLL(sys.argv[1])
lib.rawi_load.restype = ctypes.c_void_p
lib.rawi_load.argtypes = [ctypes.c_char_p]
lib.rawi_run_conf.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_int32), ctypes.c_size_t,
                              ctypes.POINTER(ctypes.c_int32), ctypes.POINTER(ctypes.c_float)]
m = lib.rawi_load(sys.argv[3].encode())
assert m, "CRawi did not load the model"
host = subprocess.Popen([sys.argv[2], "-", sys.argv[3], "c"], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
c2i = json.load(open(sys.argv[4], encoding="utf-8"))["char_to_idx"]
unk = c2i.get("<UNK>", 1)
DIAC = re.compile(r"[ً-ٰٟـ]|[ؐ-ؚ]")
lines = [ln for f in sys.argv[5:] for ln in open(f, encoding="utf-8").read().split("\n") if ln.strip()]
lines += [" ".join(lines[i:i + 20]) for i in range(0, len(lines), 20)]
total = diff = flips = 0
worst = 0.0
t_host = t_c = 0.0
for line in lines:
    s = DIAC.sub("", unicodedata.normalize("NFD", line))
    ids = [c2i.get(ch, c2i.get(unicodedata.normalize("NFC", ch), unk)) for ch in s]
    if not ids:
        continue
    t0 = time.perf_counter()
    host.stdin.write(struct.pack("<I%dq" % len(ids), len(ids), *ids))
    host.stdin.flush()
    n, = struct.unpack("<I", host.stdout.read(4))
    assert n == len(ids), "rawi_host refused the input"
    want = struct.unpack("<%di" % n, host.stdout.read(4 * n))
    want_conf = struct.unpack("<%df" % n, host.stdout.read(4 * n))
    t1 = time.perf_counter()
    arr = (ctypes.c_int32 * n)(*ids)
    out = (ctypes.c_int32 * n)()
    conf = (ctypes.c_float * n)()
    assert lib.rawi_run_conf(m, arr, n, out, conf) == 0
    t2 = time.perf_counter()
    t_host += t1 - t0
    t_c += t2 - t1
    total += n
    d = sum(1 for a, b in zip(out, want) if a != b)
    flips += sum(1 for a, b in zip(conf, want_conf) if (a < 0.75) != (b < 0.75))
    worst = max(worst, max(abs(a - b) for a, b in zip(conf, want_conf)))
    if d:
        diff += d
        print("DIFF", d, "in", line[:60])
host.stdin.close()
host.wait()
print("characters", total, "class differences", diff, "gate flips", flips, "largest confidence difference %.2g" % worst,
      "rawi_host %.0f ms" % (t_host * 1000), "crawi %.0f ms" % (t_c * 1000))
sys.exit(1 if diff or flips else 0)
