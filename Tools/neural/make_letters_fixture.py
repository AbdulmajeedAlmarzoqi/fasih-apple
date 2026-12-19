"""Makes Tests/FasihNeuralTextTests/Fixtures/neural_letters.json: what upstream's neural.py gives a neural voice trained
on the vowelled letters (Khaled Neural, Fasih 3.0) for Fasih's diacritized texts: [text, fix_chars(text), char_ids].

And the clauses the driver cuts for a voice that waits before speaking (`_clauses`, from its source): [pieces, clauses].

The texts: this repository's golden outputs of the Arabic pipeline (what the driver gives the voice), test_neural.py's
cases, and words put together from the pieces the rules look at.

python3 -I make_letters_fixture.py <upstream checkout> <khaled.json> <this repository>"""
import importlib.util
import ast
import json
import os
import random
import re
import sys

upstream, symbols, repo = sys.argv[1:4]
spec = importlib.util.spec_from_file_location(
    "neural", os.path.join(upstream, "addon_src", "synthDrivers", "fasih", "neural.py"))
neural = importlib.util.module_from_spec(spec)
spec.loader.exec_module(neural)

texts = []
golden = os.path.join(repo, "Tests", "Golden")
for name in ("pipeline_rawi_barq.jsonl", "pipeline_v22_rawi_barq.jsonl", "pipeline_v301_rawi_barq.jsonl"):
    path = os.path.join(golden, name)
    if os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            texts += [json.loads(line)["out"] for line in f if line.strip()]
pipeline = len(texts)
texts += ["ٱلْإِنْسَانُ كَائِنٌ ٱجْتِمَاعِيٌّ.", "ٱذْهَبُوا، ٱشْتَرَيْتُ ٱلْكِتَابَ.", "هَٰذَا ٱلْكِتَابُ.", "هَؤُلَاءِ أُولَٰئِكَ ٱلنَّاسُ.",
          "وَسَائِلُ ٱلدِفَاعِ.", "وَٱلشَّمْسُ وَٱلْقَمَرُ.", "", " ", ".", "؟", "كَيْفَ ٱلْحَالُ؟", "قَالَ: ٱقْرَأْ!", "نَعَمْ؛ لَا", "Hello 5",
          "\u00a0ٱلنَّاسُ\u00a0", "هَؤُلَاءِ", "وَأُولَٰئِكَ،", "(ٱلنَّاسُ)",
          "ثُمَّ ٱلْتَقَى بِهِ.", "ٱلْتِفَاتٌ، وَٱلْتَزَمَ", "ٱلْتَّقَى"]

rng = random.Random(301)
letters = "اٱأإبتثدذرزسشصضطظلنوفكهمءئؤ"
marks = "ًٌٍَُِّْٰ"
for _ in range(1200):
    words = []
    for _ in range(rng.randint(1, 4)):
        w = rng.choice(["", "", "", "و", "ف", "ب", "ك", "ل"])
        if w and rng.random() < .7:
            w += rng.choice("َُِ")
        w += rng.choice(["", "ال", "ٱل", "الْ", "ٱلْ", "ٱ", "ا"])
        for _ in range(rng.randint(0, 4)):
            w += rng.choice(letters)
            while rng.random() < .55:
                w += rng.choice(marks)
        words.append(rng.choice(["", "", "", "،", ".", "("]) + w + rng.choice(["", "", "", "،", ".", "؟", "؛", ":", "!"]))
    texts.append(rng.choice([" ", "  ", "\n"]).join(words))

driver = os.path.join(upstream, "addon_src", "synthDrivers", "fasih", "__init__.py")
with open(driver, encoding="utf-8") as f:
    tree = ast.parse(f.read())
wanted = [n for n in tree.body if getattr(n, "name", "") == "_clauses"
          or isinstance(n, ast.Assign) and getattr(n.targets[0], "id", "") == "_CLAUSE_END"]
scope = {"re": re}
exec(compile(ast.Module(wanted, []), driver, "exec"), scope)
clauses = []
for _ in range(400):
    pieces = []
    for _ in range(rng.randint(1, 3)):
        piece = ""
        for _ in range(rng.randint(0, 7)):
            piece += rng.choice(["ذَهَبَ", "a", "3:30", "١", "،", ",", "؛", ";", ":", ".", "؟"]) + rng.choice(["", " ", " ", "  ", "\n", "\u00a0"])
        pieces.append(piece)
    clauses.append([pieces, scope["_clauses"](pieces)])

engine = neural.Engine.__new__(neural.Engine)
engine.base = os.path.dirname(os.path.abspath(symbols))
entry = {"char_symbols": os.path.basename(symbols)}
seen, out = set(), []
for t in texts:
    if t not in seen:
        seen.add(t)
        out.append([t, neural.fix_chars(t), engine.char_ids(entry, t)])
with open(symbols, encoding="utf-8") as f:
    ids = json.load(f)
fixture = {"about": "made by Tools/neural/make_letters_fixture.py from upstream Fasih's neural.py and driver (69a994d)",
           "symbols": ids, "letters": out, "clauses": clauses}
path = os.path.join(repo, "Tests", "FasihNeuralTextTests", "Fixtures", "neural_letters.json")
with open(path, "w", encoding="utf-8") as f:
    json.dump(fixture, f, ensure_ascii=False, separators=(",", ":"))
print(len(out), "texts,", pipeline, "from the pipeline;", sum(a != b for a, b, _ in out), "changed by fix_chars;",
      os.path.getsize(path), "bytes")
