"""Checks CRawi against ONNX Runtime on every line of the given text files.

usage: verify_rawi.py librawi.dylib rawi_fasih.bin rawi_fasih.onnx vocab.json files...
Both get the same character ids (the add-on's encoding: NFD, harakat stripped).
Build the dylib with:
  clang -O2 -shared -ISources/CRawi/include Sources/CRawi/rawi.c -framework Accelerate -o librawi.dylib
"""
import ctypes
import json
import re
import sys
import time
import unicodedata

import numpy as np
import onnxruntime as ort

lib = ctypes.CDLL(sys.argv[1])
lib.rawi_load.restype = ctypes.c_void_p
lib.rawi_load.argtypes = [ctypes.c_char_p]
lib.rawi_run.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_int32), ctypes.c_size_t,
                         ctypes.POINTER(ctypes.c_int32)]
m = lib.rawi_load(sys.argv[2].encode())
assert m, "model did not load"
so = ort.SessionOptions()
so.intra_op_num_threads = 1
sess = ort.InferenceSession(sys.argv[3], so, providers=["CPUExecutionProvider"])
vocab = json.load(open(sys.argv[4], encoding="utf-8"))
c2i = vocab["char_to_idx"]
DIAC = re.compile(r"[ً-ٰٟـ]|[ؐ-ؚ]|[ۖ-ۭ]")
lines = [ln for f in sys.argv[5:] for ln in open(f, encoding="utf-8").read().split("\n") if ln.strip()]
# long inputs too: groups of lines joined
lines += [" ".join(lines[i:i + 40]) for i in range(0, len(lines), 40)]
total = diff = 0
t_ort = t_c = 0.0
for line in lines:
    s = DIAC.sub("", unicodedata.normalize("NFD", line))
    ids = [c2i.get(ch, c2i.get(unicodedata.normalize("NFC", ch), 1)) for ch in s]
    if not ids:
        continue
    t0 = time.perf_counter()
    want = sess.run(None, {"input": np.array([ids], dtype=np.int64)})[0][0]
    t1 = time.perf_counter()
    arr = (ctypes.c_int32 * len(ids))(*ids)
    out = (ctypes.c_int32 * len(ids))()
    assert lib.rawi_run(m, arr, len(ids), out) == 0
    t2 = time.perf_counter()
    t_ort += t1 - t0
    t_c += t2 - t1
    got = list(out)
    total += len(ids)
    d = sum(1 for a, b in zip(got, want) if a != b)
    if d:
        diff += d
        print("DIFF", d, "in", line[:60])
print("characters", total, "differences", diff, "ort %.1f ms" % (t_ort * 1000), "crawi %.1f ms" % (t_c * 1000))
sys.exit(1 if diff else 0)
