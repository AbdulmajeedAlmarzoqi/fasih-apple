"""Upstream's own neural_host on given requests, for the neural voices' sound fixtures (Tests/FasihNeuralTests/Fixtures).

Build neural_host from the upstream checkout first:
  clang -O2 -std=c99 -Iunit/src/ort -o neural_host addon_src/neural_host/neural_host.c addon_src/sonic/sonic.c -lm
then:
  python3 -I host_reference.py neural_host libonnxruntime.dylib model.onnx vocoder.onnx hop requests.json folder
requests.json: [{"name", "ids", "speaker", "pace", "pitch", "denoise", "gain", "tempo"}]; each gives folder/<name>.pcm."""
import json
import os
import struct
import subprocess
import sys

host, runtime, model, vocoder, hop, requests, folder = sys.argv[1:8]
p = subprocess.Popen([host, runtime, model, vocoder, hop, "4"], stdin=subprocess.PIPE, stdout=subprocess.PIPE)


def read(n):
    data = p.stdout.read(n)
    if len(data) != n:
        sys.exit("neural_host ended")
    return data


if struct.unpack("<I", read(4))[0] != 1:
    sys.exit("neural_host could not start")
with open(requests, encoding="utf-8") as f:
    todo = json.load(f)
for r in todo:
    ids = r["ids"]
    p.stdin.write(b"S" + struct.pack("<Ififffff", len(ids), r.get("pace", 1), r.get("speaker", 0), r.get("pitch", 1), 0,
                                     r.get("denoise", 0.025), r.get("gain", 1), r.get("tempo", 1))
                  + struct.pack("<%dq" % len(ids), *ids))
    p.stdin.flush()
    sound = b""
    while True:
        n = struct.unpack("<I", read(4))[0]
        if n == 0xFFFFFFFF:
            sys.exit(r["name"] + ": the request failed")
        if n == 0:
            break
        sound += read(2 * n)
    with open(os.path.join(folder, r["name"] + ".pcm"), "wb") as f:
        f.write(sound)
    print(r["name"], len(sound) // 2, "samples")
p.stdin.write(b"Q")
p.stdin.flush()
p.wait()
