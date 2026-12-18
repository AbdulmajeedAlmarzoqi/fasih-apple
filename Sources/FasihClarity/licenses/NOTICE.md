# FasihClarity: third-party code

A port of ClaritySynth's `ar_textnorm.py` by Riad Assoum (https://github.com/riadassoum/ClaritySynth, as Fasih
for NVDA ships it in `third_party/claritysynth`), under the GNU GPL (version 2 or later, as ClaritySynth's LICENSE
says), like the rest of this project. Two of its files port the parts of two libraries that `ar_textnorm.py` uses,
from ClaritySynth's `lib_pure`:

## UmmAlQura.swift: hijridate, MIT

`Gregorian(year, month, day).to_hijri()` and the Umm al-Qura calendar's tables, from **hijridate**,
https://github.com/dralshehri/hijridate. Copyright (c) Mohammed Alshehri. MIT licence: `LICENSE-hijridate.txt` in
this folder. Changes: ported from Python to Swift; only the Gregorian to Hijri conversion.

## Num2WordsArabic.swift: num2words, LGPL-2.1-or-later

The Arabic ordinals of **num2words** (`lang_AR.py`, `Num2Word_AR`), https://github.com/savoirfairelinux/num2words.

    Copyright (c) 2003, Taro Ogawa.  All Rights Reserved.
    Copyright (c) 2013, Savoir-faire Linux inc.  All Rights Reserved.
    Copyright (c) 2018, Abdullah Alhazmy, Alhazmy13.  All Rights Reserved.

This library is free software; you can redistribute it and/or modify it under the terms of the GNU Lesser General
Public License as published by the Free Software Foundation; either version 2.1 of the License, or (at your option)
any later version. The licence's text: `LICENSE-num2words-LGPL-2.1.txt` in this folder. Changes: ported from Python
to Swift; only `num2words(n, lang="ar", to="ordinal")` for an integer.
