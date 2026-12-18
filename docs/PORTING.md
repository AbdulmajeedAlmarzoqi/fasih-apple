# Porting Fasih's Python text pipeline to Swift

Fasih's NVDA add-on prepares every piece of text in Python before RHVoice speaks it.
On Apple platforms the same pipeline runs in Swift, inside the app and inside the
speech-synthesis extension that VoiceOver loads. The Swift port must produce **exactly**
the same text as the Python original, character for character; golden files made from
the original prove it.

## Where things are

| Python (upstream, read-only) | Swift target |
|---|---|
| `upstream/Fasih/addon_src/pbt/dictionary_manager.py`, `pbt_textnorm.py` | `Sources/FasihPBT` |
| `upstream/Fasih/third_party/claritysynth/ar_textnorm.py` (+ `lib_pure/num2words`, `hijridate`) | `Sources/FasihClarity` |
| `upstream/Fasih/addon_src/arabic_pipeline.py`, `scripts/ar_prep.py`, `scripts/fr_prep.py`, `addon_src/arabic/ar_tashkeel.py`, `addon_src/arabic/ar_g2p.py` `_merge_user_marks`, the driver helpers in `addon_src/synthDrivers/fasih/__init__.py` (real source since Fasih 2.0; patches of claritysynth and RHVoice's driver before) | `Sources/FasihText` |

`upstream/Fasih` is a checkout of [riadassoum/Fasih](https://github.com/riadassoum/Fasih): by
default `../upstream/Fasih`, beside this package, or wherever `FASIH_UPSTREAM` points.
The patched Python as it actually runs is in `Tools/reference/build/fasih_ref/` (made by
`Tools/reference/build_reference.sh`); when the upstream file and a patch disagree, that
built copy is the truth.

Data files the Python loads are copied to `Resources/Text/` (for example
`Default-dic.json`, `emojis.json`). Swift code receives the folder URL explicitly (no
`Bundle.module`): the app and the extension pass their bundle's resource folder, and
tests pass `<package>/Resources/Text`.

## Rules for the port

1. **Code points, never Characters.** Python strings are sequences of code points. A Swift
   `Character` is a grapheme cluster, and an Arabic letter with its harakat is one cluster.
   Iterate `unicodeScalars` (or `String.scalars`), measure with `pyLen`, slice with
   `s.py(a, b)`. `FasihTextSupport/PyString.swift` has `str` methods with Python semantics
   (`pyStrip`, `pySplit`, `pyIsAlpha`, `pyCategory`, `pyReplace`, `nfc`/`nfd`, ...).
2. **Regular expressions go through `PyRegex`** (`re(pattern, flags)`), never directly through
   `NSRegularExpression` or Swift `Regex`. It rewrites `\w \W \b \B`, character-class
   literals, stray braces and `(?P<..>)` so ICU behaves like Python's `re` (ICU's `\w`
   matches harakat, Python's does not: this changes `\b` around every vowelled word).
   Use its `sub` (Python templates `\1`, `\g<name>`), `search`, `match`, `fullmatch`,
   `finditer`, `findall`, `split`. Positions (`start`/`end`) are code-point offsets.
   Write patterns as Swift raw strings `#"..."#` when they contain backslashes; ICU
   understands `َ`, `\x41`, `\U0001F600` like Python's `re` does.
   Compile each regex once (`static let`), as the Python compiles at module level.
3. **Same structure, same names.** Keep each Python function as a Swift function with the
   same name in camelCase and a doc comment saying which Python function it ports. Keep the
   original comments that explain *why*. Keep the order of steps exactly.
4. **Module-level state** (dictionaries loaded once) becomes a `final class` whose data is
   immutable after loading, so it can be shared between threads (`Sendable`). Options that
   the Python keeps in module globals become explicit parameters or a value-type options struct.
5. **No silent improvements.** If the Python has a quirk, port the quirk. If you find a real
   bug, keep the Python behaviour, note it in a comment where it is ported, and report it
   upstream or in this project's issues.
6. **Errors**: where the Python catches an exception and falls back, the Swift falls back the
   same way (it never throws out of the pipeline). Python code that would raise on an input
   the golden files contain must be matched by the same fallback result.
7. **Tests**: each module has golden tests (`Tests/Golden/<module>.<function>.jsonl`, made by
   `Tools/golden/make_goldens.sh` from `Tests/Corpus/*.txt`). Every case must pass. You may
   add input lines to a corpus file of your own (`Tests/Corpus/<module>.txt`) and a line to
   `make_goldens.sh` for them, but do not change the existing corpora or golden files.
   The reference runs with `Tools/reference/build/venv/bin/python -I Tools/reference/ref.py call <module>.<function> < input.txt`.
8. **Keep changes to one target**: a change to the port touches its own target and test
   directories (and its own corpus and golden additions), so it can be reviewed and tested
   alone, for example with `swift test --filter <TheTargetTests>`. To keep a separate build
   beside another one, give it its own scratch path (`swift test --scratch-path .build-<name>`);
   `.build-*` folders are ignored by Git. Set `DEVELOPER_DIR` when the active developer
   directory is not Xcode's.
9. **Performance matters**: this code runs between a VoiceOver key press and the first sound.
   Avoid quadratic work on long strings, recompiling regexes, or rebuilding tables per call.
