import Foundation
import FasihTextSupport

// pbt_textnorm.py: LatinTransliterator, Num2WordsAr, ArNorm.

extension PBTTextNorm {
    // MARK: - LatinTransliterator

    /// `LatinTransliterator`: Latin words in a rough, vowelled Arabic spelling.
    public enum LatinTransliterator {
        /// `SINGLE_LETTER_MAP`
        public static let singleLetterMap = PBTDict(PBTStrings.singleLetterMap)
        /// `LATIN_CHAR_MAP`
        public static let latinCharMap = PBTDict(PBTStrings.latinCharMap)
        /// `LATIN_COMBOS` (applied in this order)
        public static let latinCombos: [(String, String)] = PBTStrings.latinCombos
        /// `KNOWN_NAMES`
        public static let knownNames = PBTDict(PBTStrings.knownNames)

        /// `PAT_LATIN_WORD`
        static let patLatinWord = pyRe(PBTStrings.patLatinWord)
        static let versionRx = pyRe(PBTStrings.versionPattern)
        static let versionTemplate = PyTemplate(PBTStrings.versionTemplate, groups: 1)
        static let cSoftRx = PyRegex("c(?=[eiy])")
        static let gSoftRx = PyRegex("g(?=[eiy])")
        static let xInitialRx = PyRegex("^x")
        static let leadingARx = pyRe(PBTStrings.leadingAPattern)
        static let leadingIRx = pyRe(PBTStrings.leadingIPattern)
        static let leadingURx = pyRe(PBTStrings.leadingUPattern)

        static let consonants = Set("bcdfghjklmnpqrstvwxyz".unicodeScalars)
        static let vowelsY = Set("aeiouy".unicodeScalars)

        /// `transliterate_word(word)`
        public static func transliterateWord(_ word: String) -> String {
            if word.isEmpty { return word }
            let lower = word.pyLower
            if let known = knownNames[lower] { return known }

            let len = word.pyLen
            if len == 1, let v = singleLetterMap[word] { return v }

            if 2 <= len && len <= 4 && word.pyIsUpper && word.pyIsAlpha {
                let spelled = word.unicodeScalars.map { singleLetterMap[String($0)] ?? String($0) }
                return spaceJoined(spelled)
            }

            var res = lower
            let r = Array(res.unicodeScalars)
            if r.count >= 4 && r.last == "e" {
                let pen = r[r.count - 2]
                let ante = r[r.count - 3]
                if consonants.contains(pen) && vowelsY.contains(ante) {
                    let prefix = String(scalars: r[..<(r.count - 3)])
                    switch ante {
                    case "a": res = prefix + PBTStrings.silentEA + String(pen)
                    case "o": res = prefix + PBTStrings.silentEO + String(pen)
                    case "i": res = prefix + PBTStrings.silentEI + String(pen)
                    case "u": res = prefix + PBTStrings.silentEU + String(pen)
                    default: res = String(scalars: r[..<(r.count - 1)])
                    }
                }
            }

            for (combo, repl) in latinCombos {
                res = res.pyReplace(combo, repl)
            }

            res = cSoftRx.sub(res) { _ in PBTStrings.seen }
            res = res.pyReplace("c", PBTStrings.kaf)
            res = gSoftRx.sub(res) { _ in PBTStrings.jeem }
            res = res.pyReplace("g", PBTStrings.jeem)
            res = xInitialRx.sub(res) { _ in PBTStrings.zain }
            res = res.pyReplace("x", PBTStrings.ks)

            var out = ""
            for ch in res.unicodeScalars {
                if let m = latinCharMap[String(ch)] { out += m } else { out.unicodeScalars.append(ch) }
            }
            if out.pyStartsWith(PBTStrings.fathaAlif) || out.pyStartsWith(PBTStrings.alif) {
                out = PBTStrings.alifHamzaFatha + leadingARx.sub("", out)
            } else if out.pyStartsWith(PBTStrings.kasraYa) || out.pyStartsWith(PBTStrings.ya) {
                out = PBTStrings.alifHamzaKasra + leadingIRx.sub("", out)
            } else if out.pyStartsWith(PBTStrings.dammaWaw) || out.pyStartsWith(PBTStrings.waw) {
                out = PBTStrings.alifHamzaDamma + leadingURx.sub("", out)
            }
            return out
        }

        /// `transliterate(text)`: "v2.1" -> "الإِصْدَار 2.1", then every Latin word.
        public static func transliterate(_ text: String) -> String {
            if text.isEmpty { return text }
            let t = versionRx.sub(text) { versionTemplate.expand($0) }
            return patLatinWord.sub(t) { transliterateWord($0.value) }
        }
    }

    // MARK: - Num2WordsAr

    /// `Num2WordsAr`: cardinal and ordinal numbers in Arabic words.
    public enum Num2WordsAr {
        public static let arabicOnes = PBTStrings.arabicOnes
        public static let arabicFeminineOnes = PBTStrings.arabicFeminineOnes
        public static let arabicOrdinal = PBTStrings.arabicOrdinal
        public static let arabicTens = PBTStrings.arabicTens
        public static let arabicHundreds = PBTStrings.arabicHundreds
        public static let arabicAppendedTwos = PBTStrings.arabicAppendedTwos
        public static let arabicTwos = PBTStrings.arabicTwos
        public static let arabicGroup = PBTStrings.arabicGroup
        public static let arabicAppendedGroup = PBTStrings.arabicAppendedGroup
        public static let arabicPluralGroups = PBTStrings.arabicPluralGroups

        /// `_process_arabic_group(group_number, group_level, remaining_number)`; only
        /// `remaining_number == 0` matters.
        static func processArabicGroup(_ groupNumber: Int, _ groupLevel: Int, remainingIsZero: Bool) -> String {
            let tens = groupNumber % 100
            let hundreds = groupNumber / 100
            var retVal = ""

            if hundreds > 0 {
                if tens == 0 && hundreds == 2 && groupLevel > 0 {
                    retVal += arabicAppendedTwos[0]
                } else {
                    retVal += arabicHundreds[hundreds]
                    if tens != 0 {
                        retVal += PBTStrings.andJoin
                    }
                }
            }

            if tens > 0 {
                if tens < 20 {
                    if tens == 2 && groupLevel > 0 && hundreds == 0 {
                        // nothing
                    } else {
                        retVal += arabicOnes[tens]
                    }
                } else {
                    let ones = tens % 10
                    let tIdx = tens / 10 - 2
                    if ones > 0 {
                        retVal += arabicOnes[ones]
                        retVal += PBTStrings.andJoin
                    }
                    retVal += arabicTens[tIdx]
                }
            }

            var s = retVal.pyStrip

            if groupLevel > 0 {
                if groupNumber == 2 {
                    if groupLevel < arabicTwos.count {
                        s = remainingIsZero ? arabicAppendedTwos[groupLevel] : arabicTwos[groupLevel]
                    }
                } else if 3 <= groupNumber && groupNumber <= 10 {
                    if groupLevel < arabicPluralGroups.count {
                        s = s + " " + arabicPluralGroups[groupLevel]
                    }
                } else if groupNumber > 0 {
                    if groupLevel < arabicGroup.count {
                        let gName = remainingIsZero ? arabicGroup[groupLevel] : arabicAppendedGroup[groupLevel]
                        s = s + " " + gName
                    }
                }
            }
            return s.pyStrip
        }

        /// `to_cardinal(n)`
        public static func toCardinal(_ n: Int) -> String { toCardinal(PyInt(n)) }

        /// `to_cardinal(n)` for any Python int.
        static func toCardinal(_ n: PyInt) -> String {
            if n.isZero { return PBTStrings.zero }
            if n.negative { return PBTStrings.negative + toCardinal(n.negated) }

            let groups = n.groups
            var resultParts: [String] = []
            for level in stride(from: groups.count - 1, through: 0, by: -1) {
                let gNum = groups[level]
                if gNum == 0 { continue }
                let remIsZero = groups[0..<level].allSatisfy { $0 == 0 }
                let part = processArabicGroup(gNum, level, remainingIsZero: remIsZero)
                if !part.isEmpty { resultParts.append(part) }
            }
            return resultParts.joined(separator: PBTStrings.andJoin)
        }

        /// `to_ordinal(n)`
        public static func toOrdinal(_ n: Int) -> String { toOrdinal(PyInt(n)) }

        static func toOrdinal(_ n: PyInt) -> String {
            if let v = n.intValue, 1 <= v && v <= 19 {
                return arabicOrdinal[v]
            }
            let card = toCardinal(n)
            return card.pyStartsWith(PBTStrings.definiteArticle) ? card : PBTStrings.definiteArticle + card
        }
    }

    // MARK: - ArNorm

    /// `ArNorm`: numbers, dates, times, currencies, percentages, arithmetic, phone numbers,
    /// ordinals, Roman numerals, versions, symbols and abbreviations read as Arabic words.
    public enum ArNorm {
        public static let digitNames = PBTDict(PBTStrings.digitNames)
        public static let ordUnitsM = PBTStrings.ordUnitsM
        public static let ordUnitsF = PBTStrings.ordUnitsF
        public static let months = PBTStrings.months
        public static let diacOrdinalHours = PBTStrings.diacOrdinalHours
        /// `SYMBOLS` (replaced in this order)
        public static let symbols: [(String, String)] = PBTStrings.symbols

        static let patTimeColon = pyRe(PBTStrings.patTimeColon, .ignoreCase)
        static let patTimeSingle = pyRe(PBTStrings.patTimeSingle, .ignoreCase)
        static let patTimeStandalone = pyRe(PBTStrings.patTimeStandalone, .ignoreCase)
        static let patVersionClean = pyRe(PBTStrings.patVersionClean)
        static let patVersionV = pyRe(PBTStrings.patVersionV)
        static let patVersionMultidot = pyRe(PBTStrings.patVersionMultidot)
        static let patDecimal = pyRe(PBTStrings.patDecimal)
        static let patInteger = pyRe(PBTStrings.patInteger)
        static let datesRx = pyRe("\\b(\\d{1,2})[/\\-](\\d{1,2})[/\\-](\\d{2,4})\\b")
        static let percentRx = pyRe("(\\d+(?:\\.\\d+)?)\\s*%")
        static let perMilleRx = pyRe(PBTStrings.perMillePattern)
        static let plusRx = pyRe("(?<=\\d)\\s*\\+\\s*(?=\\d)")
        static let minusRx = pyRe(PBTStrings.minusPattern)
        static let timesRx = pyRe(PBTStrings.timesPattern)
        static let divideRx = pyRe(PBTStrings.dividePattern)
        static let equalsRx = pyRe("(?<=\\d)\\s*=\\s*")
        static let phoneRx = pyRe("\\+?\\d[\\d\\s\\-]{6,}\\d")
        static let nonDigitRx = pyRe("\\D")
        static let ordinalsRx = pyRe(PBTStrings.ordinalsPattern)
        static let romanRx = pyRe("\\b(?=[IVX]+\\b)[IVX]{1,5}\\b")
        static let spacesRx = pyRe("\\s{2,}")
        static let versionCleanTemplate = PyTemplate("\\1 \\2", groups: 2)
        static let versionVTemplate = PyTemplate(PBTStrings.versionTemplateDefinite, groups: 1)

        /// A regex group of digits (`\d+`) as an Int (Python's `int()` of it).
        @inline(__always)
        static func int(_ s: String?) -> Int { PyInt(s ?? "")?.intValue ?? 0 }

        /// `spell_digits(digits)`: digit by digit.
        public static func spellDigits(_ digits: String) -> String {
            spaceJoined(digits.unicodeScalars.map { digitNames[String($0)] ?? String($0) })
        }

        /// `cardinal(n)`: `Num2WordsAr.to_cardinal(int(n))`, or `str(n)` when `int(n)`
        /// fails ("3.5" stays "3.5").
        public static func cardinal(_ n: String) -> String {
            guard let v = PyInt(n) else { return n }
            return Num2WordsAr.toCardinal(v)
        }

        public static func cardinal(_ n: Int) -> String { Num2WordsAr.toCardinal(n) }

        /// `ordinal_definite(n, feminine)`
        public static func ordinalDefinite(_ n: Int, feminine: Bool = true) -> String {
            ordinalDefinite(PyInt(n), feminine: feminine)
        }

        /// `ordinal_definite(n, feminine)` for any Python int.
        static func ordinalDefinite(_ big: PyInt, feminine: Bool = true) -> String {
            guard let n = big.intValue, -1000 < n && n < 1000 else { return Num2WordsAr.toOrdinal(big) }
            let tbl = feminine ? ordUnitsF : ordUnitsM
            if 1 <= n && n <= 10 { return tbl[n] }
            if n == 11 { return feminine ? PBTStrings.hadiyaAshra : PBTStrings.hadiyaAshar }
            if n == 12 { return feminine ? PBTStrings.thaniyaAshra : PBTStrings.thaniyaAshar }
            if 13 <= n && n <= 19 {
                let u = tbl[n - 10].pyReplace(PBTStrings.definiteArticle, "", 1)
                return PBTStrings.definiteArticle + u + (feminine ? PBTStrings.ashraSuffix : PBTStrings.asharSuffix)
            }
            if n == 20 { return PBTStrings.ishrun }
            if n == 30 { return PBTStrings.thalathun }
            if 21 <= n && n <= 39 {
                let u = tbl[n % 10]
                let t10 = n / 10 == 2 ? PBTStrings.ishrun : PBTStrings.thalathun
                return u + PBTStrings.andJoin + t10
            }
            return Num2WordsAr.toOrdinal(n)
        }

        /// `get_diac_minute(mi)`
        public static func getDiacMinute(_ mi: Int) -> String { getDiacMinute(PyInt(mi)) }

        /// `get_diac_minute(mi)` for any Python int.
        static func getDiacMinute(_ big: PyInt) -> String {
            guard let mi = big.intValue else { return PBTStrings.wa + Num2WordsAr.toCardinal(big) + PBTStrings.minutesMany }
            switch mi {
            case 0: return ""
            case 1: return PBTStrings.minuteOne
            case 2: return PBTStrings.minuteTwo
            case 15: return PBTStrings.minuteQuarter
            case 20: return PBTStrings.minuteThird
            case 30: return PBTStrings.minuteHalf
            case 40: return PBTStrings.minuteToThird
            case 45: return PBTStrings.minuteToQuarter
            case 3...10: return PBTStrings.wa + cardinal(mi) + PBTStrings.minutesFew
            default: return PBTStrings.wa + cardinal(mi) + PBTStrings.minutesMany
            }
        }

        /// `x_dates(t)`: d/m/y and d-m-y dates.
        public static func xDates(_ t: String) -> String {
            datesRx.sub(t) { m in
                let d = int(m.group(1)), mo = int(m.group(2))
                var y = int(m.group(3))
                if 1 <= d && d <= 31 && 1 <= mo && mo <= 12 {
                    if y < 100 {
                        y += y < 50 ? 2000 : 1900
                    }
                    let dStr = ordinalDefinite(d, feminine: false)
                    let mStr = months[mo]
                    let yStr = cardinal(y)
                    return dStr + PBTStrings.min + mStr + " " + yStr
                }
                return m.value
            }
        }

        /// The period of a time: morning, evening or none ("a.m." contains neither "am" nor
        /// "ص": none, as in the Python).
        static func periodWord(_ periodStr: String?) -> String {
            guard let p = periodStr, !p.isEmpty else { return "" }
            let pLower = p.pyLower
            if pLower.pyContains(PBTStrings.sad) || pLower.pyContains("am") { return PBTStrings.morning }
            if pLower.pyContains(PBTStrings.meem) || pLower.pyContains("pm") { return PBTStrings.evening }
            return ""
        }

        /// `x_times(t)`
        public static func xTimes(_ text: String) -> String {
            if text.isEmpty { return text }
            var t = text

            // 1. Colon Time (e.g. 11:00, 11:15, 11:30, 5:30 م, الساعة 11:00)
            t = patTimeColon.sub(t) { m in
                let h = int(m.group(1))
                let mi = int(m.group(2))
                let sec = m.group(3) != nil ? int(m.group(3)) : -1
                if !(0 <= h && h <= 23 && 0 <= mi && mi <= 59) {
                    return m.value
                }
                var period = periodWord(m.group(4))
                var hh = h
                if h == 0 {
                    hh = 12
                    if period.isEmpty { period = PBTStrings.midnight }
                } else if h == 12 {
                    hh = 12
                    if period.isEmpty { period = PBTStrings.noon }
                } else if h > 12 {
                    hh = h - 12
                    if period.isEmpty { period = PBTStrings.evening }
                } else if 1 <= h && h < 12 {
                    hh = h
                    if period.isEmpty && (m.group(1) ?? "").pyStartsWith("0") {
                        period = PBTStrings.morning
                    }
                }
                let hourWord = 1 <= hh && hh <= 12 ? diacOrdinalHours[hh] : ordinalDefinite(hh, feminine: true)
                var minWord = getDiacMinute(mi)
                if !minWord.isEmpty { minWord = " " + minWord }
                var secWord = ""
                if sec > 0 {
                    secWord = PBTStrings.andJoin + cardinal(sec) + PBTStrings.seconds
                }
                return hourWord + minWord + secWord + (period.isEmpty ? "" : " " + period)
            }

            // 2. Explicit "الساعة X" Pattern (e.g. الساعة 11, الساعة 11 صباحاً)
            t = patTimeSingle.sub(t) { m in
                let h = int(m.group(1))
                if !(1 <= h && h <= 24) {
                    return m.value
                }
                var period = periodWord(m.group(2))
                var hh = h
                if hh == 24 || hh == 0 {
                    hh = 12
                    if period.isEmpty { period = PBTStrings.midnight }
                } else if hh == 12 {
                    if period.isEmpty { period = PBTStrings.noon }
                } else if hh > 12 {
                    hh -= 12
                    if period.isEmpty { period = PBTStrings.evening }
                }
                let hourWord = 1 <= hh && hh <= 12 ? diacOrdinalHours[hh] : ordinalDefinite(hh, feminine: true)
                return PBTStrings.theHour + hourWord + (period.isEmpty ? "" : " " + period)
            }

            // 3. Standalone hour with period (e.g. 11 صباحاً, 11 ص, 11 مساءً, 11 م)
            t = patTimeStandalone.sub(t) { m in
                let hh = int(m.group(1))
                let period = periodWord(m.group(2))
                let hourWord = 1 <= hh && hh <= 12 ? diacOrdinalHours[hh] : ordinalDefinite(hh, feminine: true)
                return (hourWord + " " + period).pyStrip
            }
            return t
        }

        /// `x_currency(t)`: amounts with a currency of the dictionary.
        public static func xCurrency(_ text: String, dictionaries dm: DictionaryManager) -> String {
            var t = text
            for c in dm.currencyPatterns {
                let name = c.name
                t = c.after.sub(t) { m in cardinal(m.group(1) ?? "") + " " + name }
                if let before = c.before {
                    t = before.sub(t) { m in cardinal(m.group(1) ?? "") + " " + name }
                }
            }
            return t
        }

        /// `x_percent(t)`
        public static func xPercent(_ text: String) -> String {
            var t = percentRx.sub(text) { m in cardinal(m.group(1) ?? "") + PBTStrings.percentWord }
            t = perMilleRx.sub(t) { m in cardinal(m.group(1) ?? "") + PBTStrings.perMilleWord }
            return t
        }

        /// `x_math(t)`
        public static func xMath(_ text: String) -> String {
            var t = plusRx.sub(text) { _ in PBTStrings.plusWord }
            t = minusRx.sub(t) { _ in PBTStrings.minusWord }
            t = timesRx.sub(t) { _ in PBTStrings.timesWord }
            t = divideRx.sub(t) { _ in PBTStrings.divideWord }
            t = equalsRx.sub(t) { _ in PBTStrings.equalsWord }
            return t
        }

        /// `x_phone(t)`: long digit sequences, digit by digit.
        public static func xPhone(_ text: String) -> String {
            phoneRx.sub(text) { m in
                let s = m.value
                let plus = s.pyStartsWith("+")
                let digits = nonDigitRx.sub("", s)
                let out = spellDigits(digits)
                return plus ? PBTStrings.phonePlus + out : out
            }
        }

        /// `x_ordinals(t)`: الـ5 -> الخامسة
        public static func xOrdinals(_ text: String) -> String {
            ordinalsRx.sub(text) { m in ordinalDefinite(int(m.group(1))) }
        }

        static let roman: [(String, Int)] = [
            ("XXI", 21), ("XIX", 19), ("XVIII", 18), ("XVII", 17),
            ("XVI", 16), ("XIV", 14), ("XIII", 13), ("XII", 12),
            ("XI", 11), ("VIII", 8), ("VII", 7), ("VI", 6),
            ("XX", 20), ("XV", 15), ("IX", 9), ("IV", 4),
            ("X", 10), ("V", 5), ("III", 3), ("II", 2), ("I", 1),
        ]

        /// `x_roman(t)`
        public static func xRoman(_ text: String) -> String {
            romanRx.sub(text) { m in
                let tok = m.value
                for (r, v) in roman where tok.pyEquals(r) { return ordinalDefinite(v, feminine: false) }
                return tok
            }
        }

        /// `cardinal_dec(whole, frac)`
        public static func cardinalDec(_ whole: String, _ frac: String) -> String {
            if frac.pyEquals("0") || frac.pyEquals("00") {
                return cardinal(whole) + PBTStrings.pointZero
            }
            return cardinal(whole) + PBTStrings.point + spellDigits(frac)
        }

        /// `x_numbers(t)`: versions, decimals, integers.
        public static func xNumbers(_ text: String) -> String {
            var t = patVersionClean.sub(text) { versionCleanTemplate.expand($0) }
            t = patVersionV.sub(t) { versionVTemplate.expand($0) }
            t = patVersionMultidot.sub(t) { m in
                let raw = m.group(1) ?? ""
                return raw.pySplit(".").map { cardinal($0) }.joined(separator: PBTStrings.dot)
            }
            t = patDecimal.sub(t) { m in cardinalDec(m.group(1) ?? "", m.group(2) ?? "") }
            t = patInteger.sub(t) { m in cardinal(m.value) }
            return t
        }

        /// `x_symbols(t)`
        public static func xSymbols(_ text: String) -> String {
            var t = text
            for (sym, word) in symbols where t.pyContains(sym) {
                t = t.pyReplace(sym, " " + word + " ")
            }
            return t
        }

        /// `x_abbrev(t)`: abbreviations of the dictionary. Throws where the Python raises
        /// (an expansion that is not a valid replacement template).
        public static func xAbbrev(_ text: String, dictionaries dm: DictionaryManager) throws -> String {
            var t = text
            for a in dm.abbreviationPatterns {
                t = try pySub(a.regex, a.template, t)
            }
            return t
        }

        /// `ArNorm.normalize(text)`: the text is returned unchanged where the Python raises.
        public static func normalize(_ text: String, dictionaries dm: DictionaryManager) -> String {
            if text.isEmpty || text.pyIsBlank { return text }
            do {
                var t = foldDigits(text)
                t = try xAbbrev(t, dictionaries: dm)
                t = xDates(t)
                t = xTimes(t)
                t = xCurrency(t, dictionaries: dm)
                t = xPercent(t)
                t = xMath(t)
                t = xRoman(t)
                t = xOrdinals(t)
                t = xPhone(t)
                t = xNumbers(t)
                t = xSymbols(t)
                t = spacesRx.sub(t) { _ in " " }.pyStrip
                return t.isEmpty ? text : t
            } catch {
                return text
            }
        }
    }
}
