"""Export Fasih's Rawi diacritizer (rawi_fasih.onnx) to the flat weight file CRawi reads.

The model is a character embedding, two bidirectional LSTM layers (hidden 256) and two
heads: `presence` (is there a mark on this letter?) and `value` (which mark). The ONNX
graph's output is argmax(value) where presence > 0, else 0. CRawi computes the same
thing with Accelerate, so the app needs no ONNX Runtime.

usage: export_rawi.py rawi_fasih.onnx out.bin
File layout (little-endian): "RAWI" magic, uint32 version=1, then uint32 V, E, H, C
(vocabulary, embedding size, hidden size, classes), then float32 arrays in this order:
  embedding[V][E]
  for each layer L in 0..1 (input size I = E for layer 0, 2H for layer 1):
    W[2][4H][I]  R[2][4H][H]  B[2][8H]      (ONNX LSTM layout, gate order i o f c)
  presence_w[2H] presence_b[1]  value_w[2H][C] value_b[C]
"""
import struct
import sys

import numpy as np
import onnx
from onnx import numpy_helper

src, dst = sys.argv[1], sys.argv[2]
m = onnx.load(src)
init = {t.name: numpy_helper.to_array(t) for t in m.graph.initializer}
lstms = [n for n in m.graph.node if n.op_type == "LSTM"]
assert len(lstms) == 2
for n in lstms:
    attrs = {a.name: onnx.helper.get_attribute_value(a) for a in n.attribute}
    assert attrs["direction"] == b"bidirectional", attrs
    assert "activations" not in attrs and "clip" not in attrs and "input_forget" not in attrs, attrs
emb = init["m.embedding.weight"].astype(np.float32)
V, E = emb.shape
H = 256
mm = {n.input[1]: init[n.input[1]] for n in m.graph.node if n.op_type == "MatMul"}
pres_w = [v for v in mm.values() if v.shape[1] == 1][0]
val_w = [v for v in mm.values() if v.shape[1] != 1][0]
C = val_w.shape[1]
with open(dst, "wb") as f:
    f.write(b"RAWI")
    f.write(struct.pack("<5I", 1, V, E, H, C))
    f.write(emb.tobytes())
    for n in lstms:
        W, R, B = (init[n.input[i]].astype(np.float32) for i in (1, 2, 3))
        assert W.shape[0] == 2 and W.shape[1] == 4 * H and R.shape == (2, 4 * H, H) and B.shape == (2, 8 * H)
        f.write(np.ascontiguousarray(W).tobytes())
        f.write(np.ascontiguousarray(R).tobytes())
        f.write(np.ascontiguousarray(B).tobytes())
    f.write(np.ascontiguousarray(pres_w[:, 0], dtype=np.float32).tobytes())
    f.write(np.asarray(init["m.presence_head.bias"], dtype=np.float32).tobytes())
    f.write(np.ascontiguousarray(val_w, dtype=np.float32).tobytes())
    f.write(np.asarray(init["m.value_head.bias"], dtype=np.float32).tobytes())
print("wrote", dst, "V=%d E=%d H=%d C=%d" % (V, E, H, C))
