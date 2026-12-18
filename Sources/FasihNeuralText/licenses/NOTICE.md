# FasihNeuralText: third-party code

The Arabic front end of the optional neural voices. Its two files come under different licences.

## ArabicPhonetiser.swift: CC BY-NC 4.0, noncommercial use only

A port of the files of nipponjo's tts_arabic that Fasih for NVDA downloads with its neural voices
(`tts_arabic/text/phonetise_buckwalter.py`, `symbols.py` and `__init__.py`):

- **Arabic Phonetiser** by Nawar Halabi, https://github.com/nawarhalabi/Arabic-Phonetiser, licensed under the
  Creative Commons Attribution-NonCommercial 4.0 International License,
  https://creativecommons.org/licenses/by-nc/4.0/. tts_arabic adapts it in `phonetise_buckwalter.py`, which keeps
  that licence, as tts_arabic's NOTICE.md says: the MIT licence of tts_arabic does not remove its noncommercial
  condition.
- **tts_arabic** by nipponjo, https://github.com/nipponjo/tts_arabic: nipponjo's own code is under the MIT
  licence, `LICENSE-tts_arabic.txt` in this folder.
- **Fasih's patch** of `isFixedWord` (`neural.py`, `_fix_fixed_words`), by Riad Assoum, Fasih
  (https://github.com/riadassoum/Fasih), GPL-3.0.

Changes: ported from Python to Swift, rule for rule, with the patch above applied. The file is used only by the
optional neural voices, which are themselves for noncommercial use only.

## NeuralArabic.swift: GPL-3.0

A port of Fasih's `neural.py` and of the synth driver's neural pieces, by Riad Assoum (Fasih, GPL-3.0), as the rest
of this project.
