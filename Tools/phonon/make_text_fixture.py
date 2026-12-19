"""Builds Tests/FasihPhononTests/Fixtures/phonon_text.json: upstream's prep_arabic (Fasih 3.0,
addon_src/synthDrivers/fasih/phonon.py), with the final haraka said, without it, and said in a text that goes on, on test_phonon.py's inputs, edge cases,
the diacritized sentences of the neural front end's fixture (Fasih's own pipeline output) and seeded random strings.
FasihPhononTests runs PhononArabic.prepare on the same inputs and compares code point for code point.

usage: git -C <upstream Fasih> show origin/main:addon_src/synthDrivers/fasih/phonon.py > /some/folder/phonon.py
       python3 -I make_text_fixture.py /some/folder/phonon.py <neural_frontend.json> <fixtures folder>"""
import hashlib, importlib.util, json, os, random, sys

phonon_py, neural_fixture, out_dir = sys.argv[1:4]
spec = importlib.util.spec_from_file_location("upstream_phonon", phonon_py)
phonon = importlib.util.module_from_spec(spec)
spec.loader.exec_module(phonon)

# test_phonon.py's inputs
tests = ["فُتِحَ البَابُ.", "هَذَا كِتَابٌ.", "مَرَرْتُ بِرَجُلٍ كَرِيمٍ.", "ذَهَبْتُ إِلَى المَدْرَسَةِ.", "رَأَيْتُ رَجُلًا.",
         "رَأَيْتُ رَجُلاً.", "رَبِّ العَالَمِينَ.", "هَذَا رَبُّ.", "هَذَا ذَهَبٌ؟ نَعَمْ.", "ذَهَبَ الوَلَدُ، وَعَادَ",
         "فُتِحَ البَابْ.", "ذَهَبْتُ إِلَى المَدْرَسَهْ.", "عَلَى الكُرْسِي.", "هَذِهِ عَصَا.", "قَالَ نَعَمْ.",
         "كُتِبَ الدَّرْسُ جَيِّدًا.", "ٱلْحَمْدُ لِلَّهِۖ رَبِّ ٱلْعَـٰلَمِينَ؛", "\u0631\u0628\u0650\u0651"]
edge = ["", " ", "\t\n", ".", "؟", "بِسْمِ اللَّهِ الرَّحْمَنِ الرَّحِيمِ. الساعة الثالثة عصرًا.",
        "قَالَ: «نَعَمْ».", "قَالَ: \"البَابُ\".", "(الكِتَابُ)!", "[المَدْرَسَةُ]?", "هُوَ هُنَا;ثُمَّ ذَهَبَ؛", "رَأَيْتُهُ مُبْتَسِمًا",
        "الوَلَدُ\nالبِنْتُ.", "كَلِمَةٌ   أُخْرَى\t\tهُنَا.", "مُوسَىٰ.", "فِى ٱلْأَرْضِ.", "عَلَىً.", "شَدَّةٌ.", "مُعَلِّمٌ.",
        "مَدْرَسَةٌ.", "مَدْرَسَةً.", "مَدْرَسَةٍ.", "Hello world.", "مرحبا Hello.", "١٢٣.", "ءٌ.", "أَ.", "عَصًا.", "فَتًى.",
        "هُدًى.", "سَمَاءٌ.", "سَمَاءً."]
front = [e[0] for e in json.load(open(neural_fixture, encoding="utf-8"))["front"] if isinstance(e, list) and e]

rng = random.Random(23)
alphabet = ([chr(c) for c in range(0x0621, 0x064B)] * 3 + [chr(c) for c in range(0x064B, 0x0653)] * 4 +
            ["\u0671", "\u0640", "\u0670", "\u06d6", "\u06da", "\u06e1", "\u06ed", "\u08f0", "\u0649", "\u0629"] +
            list(".!?؟،,:;؛\"')]«»“” \t\n") + [" "] * 12 + list("abcXYZ019٣"))
random_inputs = ["".join(rng.choice(alphabet) for _ in range(rng.randint(1, 40))) for _ in range(3000)]

inputs = tests + edge + front + random_inputs
data = {
    "about": __doc__.splitlines()[0],
    "sha256": hashlib.sha256(open(phonon_py, "rb").read()).hexdigest(),
    "counts": {"tests": len(tests), "edge": len(edge), "front": len(front), "random": len(random_inputs)},
    # the final haraka said, not said, and said in a text that goes on (ends=False)
    "cases": [[x, phonon.prep_arabic(x, True), phonon.prep_arabic(x, False), phonon.prep_arabic(x, True, False)] for x in inputs],
}
os.makedirs(out_dir, exist_ok=True)
with open(os.path.join(out_dir, "phonon_text.json"), "w", encoding="utf-8") as f:
    json.dump(data, f, ensure_ascii=False, indent=0)
    f.write("\n")
print("wrote %d cases" % len(inputs))
