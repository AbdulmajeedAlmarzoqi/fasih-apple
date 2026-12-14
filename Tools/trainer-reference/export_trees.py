"""The original's tree_*.pkl of a training folder as the native trainer's tree_*.json (question, yes, no per node;
the leaves' pdfs in node order), next to them as tree_*.ref.json, for ReferenceTests.
usage: export_trees.py TRAIN_DIR"""
import glob, json, os, pickle, sys
import numpy as np

for p in sorted(glob.glob(os.path.join(sys.argv[1], "tree_*.pkl"))):
    nodes = pickle.load(open(p, "rb"))
    q, y, n, pdfs, size = [], [], [], [], 0
    for nd in nodes:
        leaf = bool(nd.get("leaf"))
        q.append(-1 if leaf else int(nd["q"])); y.append(-1 if leaf else int(nd["yes"])); n.append(-1 if leaf else int(nd["no"]))
        if leaf:
            v = np.asarray(nd["pdf"], np.float32); size = len(v); pdfs += [float(x) for x in v]
    json.dump({"question": q, "yes": y, "no": n, "pdfSize": size, "pdfs": pdfs}, open(p[:-4] + ".ref.json", "w"))
print("exported", len(glob.glob(os.path.join(sys.argv[1], "tree_*.pkl"))))
